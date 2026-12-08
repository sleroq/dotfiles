{ config, lib, ... }:
let
  cfg = config.sleroq.slusha;
  backend = config.virtualisation.oci-containers.backend;
  containerCli = lib.getExe config.virtualisation.${backend}.package;
  socketDir = "/app/link-reader";
  readerEnvironment.LINK_READER_SOCKET = "${socketDir}/reader.sock";
  socketMount = "${cfg.dataDir}/link-reader:${socketDir}";
  bridgeName = "slusha-lr0";
  blockedEgressRanges = [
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
{
  options.sleroq.slusha = {
    enable = lib.mkEnableOption "Slusha Telegram bot";
    image = lib.mkOption {
      type = lib.types.str;
      description = "OCI image to run";
    };
    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/slusha";
      description = "Directory containing Slusha's persistent data";
    };
    environmentFile = lib.mkOption {
      type = lib.types.path;
      description = "Environment file containing Slusha secrets";
    };
    cloudflared = {
      tunnel = lib.mkOption {
        type = lib.types.str;
        description = "Locally managed Cloudflare Tunnel that serves Slusha";
      };
      hostname = lib.mkOption {
        type = lib.types.str;
        default = "slusha.cum.army";
        description = "Public hostname for Slusha";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = backend != null;
        message = "OCI containers backend must be configured for Slusha to work";
      }
    ];
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 65532 65532 -"
      "d ${cfg.dataDir}/tmp 0750 65532 65532 -"
      "d ${cfg.dataDir}/log 0750 65532 65532 -"
      "d ${cfg.dataDir}/data 0750 65532 65532 -"
      "d ${cfg.dataDir}/link-reader 0700 65532 65532 -"
    ];
    networking.firewall.extraCommands = ''
      iptables -N SLUSHA-LINK-READER 2>/dev/null || iptables -F SLUSHA-LINK-READER
      iptables -C FORWARD -i ${bridgeName} -j SLUSHA-LINK-READER 2>/dev/null || iptables -I FORWARD 1 -i ${bridgeName} -j SLUSHA-LINK-READER
      iptables -C INPUT -i ${bridgeName} -j DROP 2>/dev/null || iptables -I INPUT 1 -i ${bridgeName} -j DROP
      ip6tables -C INPUT -i ${bridgeName} -j DROP 2>/dev/null || ip6tables -I INPUT 1 -i ${bridgeName} -j DROP
      ip6tables -C FORWARD -i ${bridgeName} -j DROP 2>/dev/null || ip6tables -I FORWARD 1 -i ${bridgeName} -j DROP
      iptables -A SLUSHA-LINK-READER -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
      ${lib.concatMapStringsSep "\n" (
        range: "iptables -A SLUSHA-LINK-READER -d ${range} -j DROP"
      ) blockedEgressRanges}
      iptables -A SLUSHA-LINK-READER -j RETURN
    '';
    networking.firewall.extraStopCommands = ''
      iptables -D FORWARD -i ${bridgeName} -j SLUSHA-LINK-READER 2>/dev/null || true
      iptables -D INPUT -i ${bridgeName} -j DROP 2>/dev/null || true
      ip6tables -D INPUT -i ${bridgeName} -j DROP 2>/dev/null || true
      ip6tables -D FORWARD -i ${bridgeName} -j DROP 2>/dev/null || true
      iptables -F SLUSHA-LINK-READER 2>/dev/null || true
      iptables -X SLUSHA-LINK-READER 2>/dev/null || true
    '';
    systemd.services.slusha-link-reader-network = {
      requires = lib.optional (backend == "docker") "docker.service";
      after = lib.optional (backend == "docker") "docker.service";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script =
        if backend == "docker" then
          ''
            ${containerCli} network inspect slusha-link-reader-egress >/dev/null 2>&1 ||
              ${containerCli} network create \
                --driver bridge \
                --subnet 172.31.0.0/24 \
                --gateway 172.31.0.1 \
                --opt com.docker.network.bridge.name=${bridgeName} \
                --opt com.docker.network.bridge.enable_icc=false \
                slusha-link-reader-egress
          ''
        else
          ''
            ${containerCli} network inspect slusha-link-reader-egress >/dev/null 2>&1 ||
              ${containerCli} network create \
                --driver bridge \
                --subnet 172.31.0.0/24 \
                --gateway 172.31.0.1 \
                --interface-name ${bridgeName} \
                --disable-dns \
                --opt isolate=true \
                slusha-link-reader-egress
          '';
    };
    systemd.services."${backend}-slusha-link-reader" = {
      requires = [ "slusha-link-reader-network.service" ];
      after = [ "slusha-link-reader-network.service" ];
    };
    virtualisation.oci-containers.containers.slusha-link-reader = {
      inherit (cfg) image;
      autoStart = true;
      pull = "newer";
      cmd = [
        "bun"
        "src/link-reader/server.ts"
      ];
      user = "65532:65532";
      environment = readerEnvironment;
      volumes = [ socketMount ];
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
    virtualisation.oci-containers.containers.slusha = {
      inherit (cfg) image;
      autoStart = true;
      pull = "newer";
      ports = [ "127.0.0.1:18080:8080" ];
      environmentFiles = [ cfg.environmentFile ];
      user = "65532:65532";
      environment = readerEnvironment // {
        DENO_DIR = "/app/tmp/deno";
      };
      dependsOn = [ "slusha-link-reader" ];
      volumes = [
        "${socketMount}:ro"
        "${cfg.dataDir}/data:/app/data"
        "${cfg.dataDir}/tmp:/app/tmp"
        "${cfg.dataDir}/log:/app/log"
      ];
    };
    sleroq.cloudflared.tunnels.${cfg.cloudflared.tunnel}.routes.${cfg.cloudflared.hostname} =
      "http://127.0.0.1:18080";
  };
}
