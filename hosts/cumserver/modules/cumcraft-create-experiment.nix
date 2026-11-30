{
  config,
  lib,
  pkgs,
  ...
}:
let
  name = "cumcraft-create-experiment";
  password = config.age.secrets.cumcraftEasyAuthPassword;
in
{
  age.secrets.cumcraftEasyAuthPassword = {
    file = ../secrets/cumcraftEasyAuthPassword;
    owner = "minecraft";
  };

  services.cumcraft = {
    enable = true;
    serverName = name;
    easyAuth = {
      passwordFile = password.path;
      globalPasswordOnly = true;
    };
    bluemap = {
      enable = true;
      livePlayers = true;
    };
    extraMods."create-fly-26.3-6.0.9-2-server.jar" = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/dKvj0eNn/versions/Y5Ryytu0/create-fly-26.3-6.0.9-2-server.jar";
      hash = "sha256-S1TSkrdj368Jwt5+3R0HKXbtI1ybkImFd/tpNI13Q3Q=";
    };
  };

  services.minecraft-servers.servers.${name} = {
    openFirewall = true;
    # Leave room for the rest of cumserver's services.
    jvmOpts = lib.mkForce "-Xms2G -Xmx3G -XX:MaxDirectMemorySize=1G -XX:MaxMetaspaceSize=512M -Dfabric.modsFolder=.cumcraft-mods";
    serverProperties = {
      motd = lib.mkForce name;
      level-seed = "983821401781224";
      white-list = lib.mkForce false;
    };
    extraStartPre = lib.mkAfter ''
      install -CDm 0644 ${pkgs.writeText "create-experiment-bluemap-world.conf" ''
        world: "world"
        dimension: "minecraft:overworld"
        name: "${name}"
        start-pos: { x: 0, z: 0 }
        render-mask: [{ min-x: -1472, max-x: 1471, min-z: -1472, max-z: 1471 }]
      ''} config/bluemap/maps/world.conf
    '';
  };

  systemd.services."minecraft-server-${name}" = {
    restartTriggers = [ password.file ];
    serviceConfig.TimeoutStopSec = lib.mkForce "120s";
  };

  services.caddy.virtualHosts."cum.army".extraConfig = ''
    redir /create-experiment/map /create-experiment/map/ 308
    handle_path /create-experiment/map/* {
      reverse_proxy 127.0.0.1:8100
    }
  '';
}
