{
  config,
  inputs,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  divAddress = (import ../../shared/secrets/tailnet.nix).div;
in
{
  imports = [
    ../../modules/tailnet-server.nix
    (modulesPath + "/profiles/qemu-guest.nix")
    ./agent-jobs.nix
    ./disk-config.nix
    ./github-runner.nix
    ./kopoka.nix
    ./remnanode.nix
    ./slusha.nix
    ./starflake.nix
    ./telegram-bot-api.nix
    ../../modules/attic-cache.nix
    ../../modules/cloudflared.nix
    ../../modules/feishin.nix
    ../../modules/navidrome.nix
    ../../modules/sftpgo.nix
    ../../modules/tuwunel.nix
  ];

  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 10;
  };
  boot.loader.efi.canTouchEfiVariables = false;
  boot.tmp.cleanOnBoot = true;

  networking = {
    hostName = "div";
    useDHCP = true;
    firewall = {
      enable = true;
      interfaces.tailscale0.allowedTCPPorts = [
        4533 # Navidrome music server
        5000 # Private container registry
        8008 # Matrix Tuwunel server
        9100 # Prometheus node exporter metrics
        9882 # Prometheus Podman exporter metrics
      ];
    };
  };

  swapDevices = [
    {
      device = "/swapfile";
      size = 4096;
    }
  ];

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      AuthorizedKeysFile = ".ssh/authorized_keys /etc/ssh/authorized_keys.d/%u";
      KbdInteractiveAuthentication = false;
      PasswordAuthentication = false;
    };
  };

  services.journald.settings.Journal.SystemMaxUse = "500M";

  services.alloy = {
    enable = true;
    extraFlags = [
      "--server.http.listen-addr=127.0.0.1:12345"
      "--disable-reporting"
    ];
  };
  age.secrets.divLokiPassword.file = ../../shared/secrets/divLokiPassword;
  systemd.services.alloy.serviceConfig.LoadCredential = [
    "loki-password:${config.age.secrets.divLokiPassword.path}"
  ];
  environment.etc."alloy/config.alloy".text = ''
    discovery.relabel "journal" {
      targets = []

      rule {
        source_labels = ["__journal__systemd_unit"]
        target_label = "unit"
      }
      rule {
        source_labels = ["__journal_priority_keyword"]
        target_label = "level"
      }
    }

    loki.source.journal "journal" {
      labels = { instance = "Div" }
      relabel_rules = discovery.relabel.journal.rules
      forward_to = [loki.write.cumserver.receiver]
    }

    loki.write "cumserver" {
      endpoint {
        url = "https://cum.army/loki/api/v1/push"
        basic_auth {
          username = "div"
          password_file = sys.env("CREDENTIALS_DIRECTORY") + "/loki-password"
        }
      }
    }
  '';

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    settings.publish = {
      disable-publishing = false;
      publish-addresses = true;
      publish-workstation = true;
    };
  };

  services.tailscale = {
    enable = true;
    openFirewall = true;
    extraSetFlags = [ "--hostname=div" ];
  };

  services.qemuGuest.enable = true;

  sleroq.cloudflared = {
    enable = true;
    protocol = "http2";
    tunnels.music = {
      id = "fcb39dde-46c0-4819-972c-49867b813bcc";
      credentialsFile = config.age.secrets.cloudflaredDivCredentials.path;
      restartTriggers = [ config.age.secrets.cloudflaredDivCredentials.file ];
    };
  };

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK72BBTnP5Os5ZQfS1BuigNzWMqNFl7lgUH4CJq1bl9P cantundo@pm.me"
  ];

  sleroq.navidrome = {
    enable = true;
    listenAddress = "0.0.0.0";
    cloudflared = {
      tunnel = "music";
      hostname = "music.cum.army";
    };
    environmentFile = config.age.secrets.navidromeEnv.path;
    metrics = {
      enable = true;
      path = "/metrics_itslocalanyway";
    };
  };

  services.navidrome.settings.ListenBrainz =
    let
      koito = inputs.self.nixosConfigurations.cumserver.config.cumserver.koito;
    in
    {
      Enabled = true;
      BaseURL = "https://${koito.domain}/apis/listenbrainz/1";
    };

  sleroq.feishin = {
    enable = true;
    image = "ghcr.io/jeffvli/feishin:1.17.0";
    # The Web Audio processing path can be silent even when the browser has
    # successfully fetched the stream. Use the native media element instead.
    webAudio = false;
    cloudflared = {
      tunnel = "music";
      hostname = "feishin.cum.army";
    };
  };

  sleroq.sftpgo = {
    enable = true;
    musicFolder = config.sleroq.navidrome.musicFolder;
    adminEnvironmentFile = config.age.secrets.sftpgoAdminEnv.path;
    usersFile = config.age.secrets.sftpgoUsers.path;
    cloudflared = {
      tunnel = "music";
      hostname = "music-files.cum.army";
    };
  };

  virtualisation = {
    containers.registries.settings.registry = [
      {
        location = "div.tail104b6.ts.net:5000";
        insecure = true;
      }
    ];
    podman = {
      enable = true;
      dockerCompat = false;
      defaultNetwork.settings.dns_enabled = true;
      autoPrune.enable = true;
    };
    oci-containers.backend = "podman";
    oci-containers.containers.prometheus-podman-exporter = {
      image = "quay.io/navidys/prometheus-podman-exporter:v2.1.0@sha256:37a5b9abd9cbc125cea26eac6b736f9d08a13ba39632fa5e711c847872c483d5";
      autoStart = true;
      ports = [ "${divAddress}:9882:9882" ];
      volumes = [
        "/run/podman/podman.sock:/run/podman/podman.sock:ro"
      ];
      environment = {
        CONTAINER_HOST = "unix:///run/podman/podman.sock";
      };
      extraOptions = [
        "--security-opt=label=disable"
        "--user=root"
      ];
      cmd = [ "--collector.enable-all" ];
    };
  };

  systemd.services.podman-prometheus-podman-exporter = {
    wants = [ "tailscaled.service" ];
    after = [ "tailscaled.service" ];
    # tailscaled can start before its IPv4 address is assigned. Retry until it's ready.
    preStart = ''
      ${pkgs.iproute2}/bin/ip -4 -o addr show dev tailscale0 to ${divAddress}/32 | ${pkgs.gnugrep}/bin/grep -q .
    '';
    serviceConfig.RestartSec = "10s";
  };

  services.dockerRegistry = {
    enable = true;
    listenAddress = "0.0.0.0";
    enableDelete = true;
    enableGarbageCollect = true;
  };
  systemd.services.docker-registry.environment.OTEL_TRACES_EXPORTER = "none";

  services.matrix-tuwunel = {
    enable = true;
    listenAddress = "0.0.0.0";
    registrationTokenFile = config.age.secrets.tuwunelRegistrationToken.path;
    turn = {
      enable = true;
      secretFile = config.age.secrets.tuwunelTurnSecret.path;
    };
    elementCallUrl = "https://call.cum.army";
  };

  services.prometheus.exporters.node = {
    enable = true;
    listenAddress = "0.0.0.0";
    openFirewall = false;
    enabledCollectors = [
      "systemd"
      "processes"
    ];
  };

  age.secrets.cloudflaredDivCredentials = {
    file = ../../shared/secrets/cloudflared-div.json;
  };
  age.secrets.navidromeEnv = {
    owner = "navidrome";
    group = "navidrome";
    file = ./secrets/navidromeEnv;
  };
  age.secrets.sftpgoAdminEnv = {
    owner = "navidrome";
    group = "navidrome";
    file = ./secrets/sftpgoAdminEnv;
  };
  age.secrets.sftpgoUsers = {
    owner = "navidrome";
    group = "navidrome";
    file = ./secrets/sftpgoUsers;
  };
  age.secrets.tuwunelRegistrationToken = {
    file = ./secrets/tuwunelRegistrationToken;
  };
  age.secrets.tuwunelTurnSecret = {
    file = ./secrets/tuwunelTurnSecret;
  };
  systemd.services.navidrome.restartTriggers = [
    config.age.secrets.navidromeEnv.file
  ];
  systemd.services.tuwunel.restartTriggers = [
    config.age.secrets.tuwunelRegistrationToken.file
    config.age.secrets.tuwunelTurnSecret.file
  ];

  environment.systemPackages = with pkgs; [
    curl
    git
    btop
    dust
    python3
    tmux
    vim
  ];

  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "sftpgo";

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      extra-substituters = [ "https://cache.tuwunel.chat" ];
      extra-trusted-public-keys = [
        "cache.tuwunel.chat-1:ZafUaXiRMozDa9N2SWim6EdzH0EEjWjwfvlTxXvcjLA="
      ];
    };
    optimise.automatic = true;

    gc = {
      automatic = true;
      dates = "daily";
      options = "--delete-older-than 7d";
    };
  };

  zramSwap = {
    enable = true;
    algorithm = "lz4";
  };
  systemd.oomd.enableUserSlices = true;

  system.stateVersion = "26.05";
}
