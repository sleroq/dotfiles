{
  config,
  lib,
  pkgs,
  secrets,
  ...
}:

let
  mainRelayPort = 443;
  divRelayPort = 1443;
  backendAddress = secrets.cumserverAddress;
  warsawAddress = secrets.warsawAddress;
  warsawBackendPort = 2082;
  divBackendPort = 2081;
in
{
  boot.tmp.cleanOnBoot = true;

  imports = [
    ../relay-common.nix
    ./reverse-tunnel.nix
    ./minecraft-tunnel.nix
    ./disk-config.nix
    ./coturn.nix
    ./warsaw-tunnels.nix
    ../../modules/broadcast-box.nix
    ../../modules/moq-box.nix
  ];

  networking = {
    hostName = "ru-relay";
    firewall = {
      allowedTCPPorts = [
        22
        80
        mainRelayPort
        divRelayPort
        2083 # Alternate ingress to the shared Warsaw reverse bridge
        2080 # Legacy Warsaw host via Germany's Remnawave relay
        4443 # Frankfurt REALITY with WARP egress
        7444 # Cumcraft reverse FRP bridge from slekek
        21115 # RustDesk NAT test
        21116 # RustDesk ID server
        21117 # RustDesk relay
        25565 # Cumcraft Minecraft server
      ];
      allowedUDPPorts = [ 21116 ];
      extraInputRules = ''
        ip saddr ${warsawAddress} tcp dport 7443 accept
      '';
    };
  };

  cumserver.broadcast-box = {
    enable = true;
    redis.enable = true;
    publicIPv4 = "185.147.26.212";
    instances.production = {
      domain = "alt-web.cum.army";
      port = 8080;
      udpPort = 8080;
      redisPort = 6379;
      redisDb = 0;
      stateDirectory = "broadcast-box";
      backup.enable = false;
      package = pkgs.broadcast-box.override {
        version = "moq-player-2026-12-20-1fafbbd";
        owner = "sleroq";
        rev = "1fafbbdeaed134e40e93cd0b9e07b75200807614"; # main
        hash = "sha256-BF7G6cv5R2C7Wrzw+o+Khup5sQIWqubKExDQ5o4tQWc=";
        vendorHash = "sha256-BiQldbnec29qoECWpOurgBNBXNYhUmZ4fb0j7SJlfcc=";
        frontendNpmDepsHash = "sha256-q9YGujT4XXbAqs1b+00JM+/o6K6dZviUeDUC8vu4fGg=";
      };
    };
  };

  services.moq-box = {
    enable = true;
    relayDomain = "moq-relay.cum.army";
  };

  services.prometheus.exporters.node.listenAddress = lib.mkForce "127.0.0.1";
  services.alloy = {
    enable = true;
    extraFlags = [
      "--server.http.listen-addr=127.0.0.1:12345"
      "--disable-reporting"
    ];
  };
  age.secrets.ruRelayMetricsPassword.file = ../../shared/secrets/ruRelayMetricsPassword;
  systemd.services.alloy.serviceConfig = {
    LoadCredential = [ "metrics-password:${config.age.secrets.ruRelayMetricsPassword.path}" ];
    BindReadOnlyPaths = [
      "${pkgs.writeText "alloy-hosts" "127.0.0.1 cum.army localhost\n::1 localhost\n"}:/etc/hosts"
    ];
  };
  environment.etc."alloy/config.alloy".text = ''
    prometheus.scrape "node" {
      targets = [{
        __address__ = "127.0.0.1:9100",
        job = "node",
        instance = "RU Relay",
        node_name = "RU Relay",
        node_type = "remote",
      }]
      scrape_interval = "60s"
      forward_to = [prometheus.remote_write.cumserver.receiver]
    }

    prometheus.scrape "moq" {
      targets = [{
        __address__ = "127.0.0.1:9101",
        job = "moq",
        instance = "RU Relay MoQ",
      }]
      scrape_interval = "60s"
      forward_to = [prometheus.remote_write.cumserver.receiver]
    }

    prometheus.remote_write "cumserver" {
      endpoint {
        url = "https://cum.army:12086/api/v1/write"
        tls_config {
          server_name = "cum.army"
        }
        basic_auth {
          username = "ru-relay"
          password_file = sys.env("CREDENTIALS_DIRECTORY") + "/metrics-password"
        }
      }
    }
  '';

  services = {
    rustdesk-server = {
      enable = true;
      signal.relayHosts = [ "ru-desk.cum.army" ];
      relay.extraArgs = [
        "-k"
        "_"
      ];
    };

    # Preserve the running bus backend so updates can be switched without a reboot.
    dbus.implementation = "dbus";

    caddy = {
      enable = true;
      email = "sleroq@cum.army";
      globalConfig = ''
        https_port 8443
        default_bind 127.0.0.1
        servers {
          protocols h1 h2
        }
      '';
      virtualHosts = {
        "http://alt-web.cum.army".extraConfig = ''
          bind 0.0.0.0
          redir https://alt-web.cum.army{uri} permanent
        '';
        "alt-web.cum.army".extraConfig = ''
          header Cross-Origin-Opener-Policy same-origin
          header Cross-Origin-Embedder-Policy require-corp
        '';
        "http://mine.cum.army".extraConfig = ''
          bind 0.0.0.0
          redir https://mine.cum.army{uri} permanent
        '';
        "mine.cum.army".extraConfig = ''
          redir /map /map/ 308
          handle_path /map/* {
            reverse_proxy 127.0.0.1:18100
          }
          handle {
            rewrite * /_cumcraft-origin{uri}
            reverse_proxy https://cum.army {
              header_up Host cum.army
            }
          }
        '';
      };
    };

    haproxy = {
      enable = true;
      config = ''
        log stdout format raw local0 info
        maxconn 8192

        defaults
          log global
          mode tcp
          option clitcpka
          option srvtcpka
          option dontlognull
          retries 2
          timeout connect 5s
          timeout client 24h
          timeout server 24h
          timeout client-fin 30s
          timeout server-fin 30s

        frontend warsaw_ingress
          bind 0.0.0.0:${toString mainRelayPort}
          no log
          tcp-request inspect-delay 5s
          tcp-request content accept if { req.ssl_hello_type 1 }
          use_backend moq_https if { req.ssl_sni -i moq-relay.cum.army }
          use_backend broadcast_box_https if { req.ssl_sni -i alt-web.cum.army }
          use_backend broadcast_box_https if { req.ssl_sni -i mine.cum.army }
          # RU-initiated connections to Warsaw are dropped upstream; reuse
          # the Warsaw-initiated bridge without changing client settings.
          default_backend warsaw_reverse

        backend moq_https
          server relay 127.0.0.1:${toString config.services.moq-box.httpsPort} check

        backend broadcast_box_https
          server caddy 127.0.0.1:8443 check

        frontend warsaw_germany_ingress
          bind 0.0.0.0:2080
          no log
          default_backend cumserver_warsaw

        backend cumserver_warsaw
          option tcp-check
          default-server inter 5s fastinter 1s downinter 1s rise 2 fall 3
          server cumserver ${backendAddress}:${toString warsawBackendPort} check

        frontend warsaw_reverse_ingress
          bind 0.0.0.0:2083
          no log
          default_backend warsaw_reverse

        backend warsaw_reverse
          server warsaw 127.0.0.1:12085 check

        frontend frankfurt_warp_ingress
          bind 0.0.0.0:4443
          no log
          default_backend frankfurt_warp

        backend frankfurt_warp
          server cumserver ${backendAddress}:4443 check

        frontend div_ingress
          bind 0.0.0.0:${toString divRelayPort}
          no log
          default_backend cumserver_div

        backend cumserver_div
          option tcp-check
          default-server inter 5s fastinter 1s downinter 1s rise 2 fall 3
          server cumserver ${backendAddress}:${toString divBackendPort} check

        frontend minecraft_ingress
          bind 0.0.0.0:25565
          no log
          default_backend slekek_minecraft

        backend slekek_minecraft
          server slekek 127.0.0.1:12565 check
      '';
    };

  };

  # Apply routing changes with HAProxy's graceful reload, preserving proxy connections.
  systemd.services.haproxy.reloadIfChanged = true;
  systemd.services.haproxy.restartTriggers = [ config.environment.etc."haproxy.cfg".source ];
  systemd.services.haproxy.serviceConfig = {
    LimitNOFILE = 65536;
    OOMScoreAdjust = -500;
  };

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIC6y8gKcayme82pVdIJnui/ZSeSnI7t8Fl+WZFPDO9i cantundo@pm.me warsaw"
  ];
}
