{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [ inputs.slusha.nixosModules.default ];

  age.secrets.slushaEnv.file = ../cumserver/secrets/slushaEnv;
  age.secrets.slushaBunEnv.file = ./secrets/slushaBunEnv;

  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_18;
    settings.listen_addresses = lib.mkForce "";
    ensureDatabases = [ "slusha" ];
    ensureUsers = [
      {
        name = "slusha";
        ensureDBOwnership = true;
      }
    ];
  };

  services.slusha = {
    enable = true;
    # The bun-pi-durable flake still pins the cache from before the search dependency change.
    package =
      let
        system = pkgs.stdenv.hostPlatform.system;
        upstream = inputs.slusha.packages.${system}.default;
      in
      (import "${inputs.slusha}/nix/package.nix" {
        pkgs = inputs.slusha.inputs.nixpkgs.legacyPackages.${system};
        source = upstream.src;
        bun = lib.findFirst (
          p: lib.getName p == "bun"
        ) (throw "Missing Slusha Bun") upstream.nativeBuildInputs;
        cacheHash = "sha256-1Z6OrWYQfg2yBoaVYB/9B4ouHnRdoVxdheOc3vCK88o=";
      }).app;
    environmentFile = config.age.secrets.slushaEnv.path;
  };
  systemd.tmpfiles.rules = [
    "d /var/lib/slusha-link-reader 0700 slusha slusha -"
  ];
  systemd.services.slusha-link-reader-network = {
    description = "Slusha link-reader isolated Podman network";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${lib.getExe config.virtualisation.podman.package} network inspect slusha-link-reader-egress >/dev/null 2>&1 ||
        ${lib.getExe config.virtualisation.podman.package} network create \
          --driver bridge \
          --subnet 172.31.0.0/24 \
          --gateway 172.31.0.1 \
          --interface-name slusha-lr0 \
          --disable-dns \
          --opt isolate=true \
          slusha-link-reader-egress
    '';
  };
  networking.firewall.extraCommands =
    let
      blocked = [
        "0.0.0.0/8"
        "10.0.0.0/8"
        "100.64.0.0/10"
        "127.0.0.0/8"
        "169.254.0.0/16"
        "172.16.0.0/12"
        "192.0.0.0/24"
        "192.0.2.0/24"
        "192.168.0.0/16"
        "198.18.0.0/15"
        "198.51.100.0/24"
        "203.0.113.0/24"
        "224.0.0.0/4"
        "240.0.0.0/4"
      ];
    in
    ''
      iptables -N SLUSHA-LINK-READER 2>/dev/null || iptables -F SLUSHA-LINK-READER
      iptables -C FORWARD -i slusha-lr0 -j SLUSHA-LINK-READER 2>/dev/null || iptables -I FORWARD 1 -i slusha-lr0 -j SLUSHA-LINK-READER
      iptables -C INPUT -i slusha-lr0 -j DROP 2>/dev/null || iptables -I INPUT 1 -i slusha-lr0 -j DROP
      ip6tables -C INPUT -i slusha-lr0 -j DROP 2>/dev/null || ip6tables -I INPUT 1 -i slusha-lr0 -j DROP
      ip6tables -C FORWARD -i slusha-lr0 -j DROP 2>/dev/null || ip6tables -I FORWARD 1 -i slusha-lr0 -j DROP
      iptables -A SLUSHA-LINK-READER -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
      ${lib.concatMapStringsSep "\n" (
        range: "iptables -A SLUSHA-LINK-READER -d ${range} -j DROP"
      ) blocked}
      iptables -A SLUSHA-LINK-READER -j RETURN
    '';
  networking.firewall.extraStopCommands = ''
    iptables -D FORWARD -i slusha-lr0 -j SLUSHA-LINK-READER 2>/dev/null || true
    iptables -D INPUT -i slusha-lr0 -j DROP 2>/dev/null || true
    ip6tables -D INPUT -i slusha-lr0 -j DROP 2>/dev/null || true
    ip6tables -D FORWARD -i slusha-lr0 -j DROP 2>/dev/null || true
    iptables -F SLUSHA-LINK-READER 2>/dev/null || true
    iptables -X SLUSHA-LINK-READER 2>/dev/null || true
  '';
  systemd.services.podman-slusha-link-reader = {
    requires = [ "slusha-link-reader-network.service" ];
    after = [ "slusha-link-reader-network.service" ];
  };
  virtualisation.oci-containers.containers.slusha-link-reader = {
    image = "div.capybara-menkent.ts.net:5000/slusha:link-reader";
    autoStart = true;
    pull = "newer";
    cmd = [
      "bun"
      "src/link-reader/server.ts"
    ];
    user = "982:979";
    environment.LINK_READER_SOCKET = "/app/link-reader/reader.sock";
    volumes = [ "/var/lib/slusha-link-reader:/app/link-reader" ];
    extraOptions = [
      "--network=slusha-link-reader-egress"
      "--dns=1.1.1.1"
      "--dns=8.8.8.8"
      "--cap-drop=ALL"
      "--security-opt=no-new-privileges"
      "--read-only"
      "--pids-limit=64"
      "--memory=512m"
    ];
  };
  systemd.services.slusha = {
    after = [
      "postgresql-setup.service"
      "podman-slusha-link-reader.service"
    ];
    requires = [ "postgresql-setup.service" ];
    wants = [ "podman-slusha-link-reader.service" ];
    restartTriggers = [
      config.age.secrets.slushaEnv.file
      config.age.secrets.slushaBunEnv.file
    ];
    path = lib.mkBefore [ config.services.postgresql.package ];
    environment = {
      PGHOST = "/run/postgresql";
      BACKUP_DIR = lib.mkForce "/var/lib/slusha-bun/backups";
      LINK_READER_SOCKET = "/var/lib/slusha-link-reader/reader.sock";
      WEB_HOST = "127.0.0.1";
      WEB_PORT = "18080";
      WEB_APP_URL = "https://slusha.cum.army";
      WHITELIST_ENABLED = "true";
    };
    # Do not poll Telegram until the existing PostgreSQL database is restored.
    unitConfig.ConditionPathExists = "/var/lib/slusha-cutover/ready";
    serviceConfig = {
      StateDirectory = lib.mkForce "slusha-bun";
      ReadOnlyPaths = [ "/var/lib/slusha-link-reader" ];
      EnvironmentFile = lib.mkForce [
        config.age.secrets.slushaEnv.path
        config.age.secrets.slushaBunEnv.path
      ];
    };
  };
  sleroq.cloudflared.tunnels.music.routes."slusha.cum.army" = "http://127.0.0.1:18080";
}
