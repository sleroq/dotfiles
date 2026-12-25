let
  inventory = import ./secrets/tailnet.nix;
  admins = [
    "portable"
    "desktop"
  ];
  clients = admins ++ [ "phone" ];
  servers = [
    "tag:div"
    "tag:cumserver"
  ];
  divPorts = [
    2080
    4533
    8008
    8790
    9100
    9599
    9882
    62053
  ];
in
{
  hosts = {
    inherit (inventory)
      portable
      desktop
      phone
      slekek
      ;
  };
  tagOwners = {
    "tag:div" = [ "autogroup:admin" ];
    "tag:cumserver" = [ "autogroup:admin" ];
  };
  grants = [
    {
      src = admins;
      dst = servers ++ [ "slekek" ];
      ip = [ "tcp:22" ];
    }
    {
      src = admins;
      dst = [ "tag:cumserver" ];
      ip = [
        "tcp:80"
        "tcp:443"
      ];
    }
    {
      src = admins;
      dst = [ "tag:div" ];
      ip = [ "tcp:5000" ];
    }
    {
      src = [ "tag:cumserver" ];
      dst = [ "tag:div" ];
      ip = map (port: "tcp:${toString port}") divPorts;
    }
    {
      src = [
        "portable"
        "slekek"
      ];
      dst = [ "desktop" ];
      ip = [ "tcp:22" ];
    }
    {
      src = [ "desktop" ];
      dst = [ "portable" ];
      ip = [ "tcp:22" ];
    }
    {
      src = [
        "portable"
        "phone"
      ];
      dst = [ "desktop" ];
      ip = [
        "tcp:47984"
        "tcp:47989-47990"
        "tcp:48010"
        "udp:47998-48000"
        "udp:48002"
        "udp:48010"
      ];
    }
    {
      src = clients;
      dst = clients;
      ip = [
        "tcp:22000"
        "udp:22000"
      ];
    }
    {
      src = [ "autogroup:member" ];
      dst = [ "slekek" ];
      ip = [
        "tcp:25565"
        "tcp:8100"
      ];
    }
    {
      src = [ inventory.peerUser ];
      dst = [ "autogroup:self" ];
      ip = [ "*" ];
    }
  ];
  tests = [
    {
      src = inventory.portable;
      accept = [
        "tag:div:22"
        "tag:cumserver:22"
        "tag:cumserver:80"
        "tag:cumserver:443"
        "desktop:22"
        "slekek:22"
      ];
      deny = [
        "tag:div:62053"
        "tag:cumserver:3100"
      ];
    }
    {
      src = inventory.desktop;
      accept = [
        "portable:22"
        "tag:cumserver:80"
        "tag:cumserver:443"
      ];
    }
    {
      src = inventory.phone;
      deny = [
        "tag:cumserver:80"
        "tag:cumserver:443"
      ];
    }
    {
      src = "tag:cumserver";
      accept = map (port: "tag:div:${toString port}") divPorts;
      deny = [
        "tag:div:22"
        "tag:div:5000"
        "desktop:22"
      ];
    }
    {
      src = "tag:div";
      deny = [
        "tag:cumserver:22"
        "desktop:22"
        "portable:22"
      ];
    }
    {
      src = inventory.slekek;
      accept = [ "desktop:22" ];
      deny = [
        "desktop:47990"
        "tag:div:22"
      ];
    }
    {
      src = inventory.peerUser;
      accept = [ "slekek:25565" ];
      deny = [
        "slekek:22"
        "slekek:25576"
        "tag:div:5000"
        "tag:cumserver:3100"
        "desktop:22"
      ];
    }
  ];
}
