{ config, pkgs, ... }:
let
  tailnet = import ../../shared/secrets/tailnet.nix;
  dataDir = "/var/lib/cumcraft-rest";
  repo = "${dataDir}/cumcraft";
in
{
  age.secrets = {
    cumcraftHtpasswd = {
      file = ../../shared/secrets/cumcraftHtpasswd.age;
      owner = "restic";
    };
    cumcraftRepoPassword.file = ../../shared/secrets/cumcraftRepoPassword.age;
    cumcraftArchivePassword.file = ../../shared/secrets/cumcraftArchivePassword.age;
  };

  # Socket activation: filter the listening socket, not just the worker.
  services.restic.server = {
    enable = true;
    inherit dataDir;
    listenAddress = "${tailnet.desktop}:8040";
    privateRepos = true;
    appendOnly = true;
    htpasswd-file = config.age.secrets.cumcraftHtpasswd.path;
  };
  systemd.sockets.restic-rest-server.socketConfig = {
    IPAddressDeny = "any";
    IPAddressAllow = "${tailnet.slekek}/32";
  };

  # ext4: snapshot the encrypted repository itself, with independent keys and
  # local timestamps. Neither the REST worker nor slekek can access this store.
  services.restic.backups.cumcraft-archive = {
    user = "root";
    repository = "/var/lib/cumcraft-archive";
    passwordFile = config.age.secrets.cumcraftArchivePassword.path;
    initialize = true;
    paths = [ repo ];
    exclude = [ "${repo}/locks" ];
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 4"
    ];
    timerConfig = {
      OnCalendar = "08:00";
      Persistent = true;
    };
  };
  systemd.services.restic-backups-cumcraft-archive = {
    unitConfig.ConditionPathExists = "${repo}/config";
    onSuccess = [ "cumcraft-prune.service" ];
    serviceConfig = {
      StateDirectory = "cumcraft-archive";
      StateDirectoryMode = "0700";
      UMask = "0077";
      PrivateNetwork = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };

  # Only prune after a successful independent snapshot.
  systemd.services.cumcraft-prune = {
    serviceConfig = {
      Type = "oneshot";
      User = "restic";
      LoadCredential = "password:${config.age.secrets.cumcraftRepoPassword.path}";
      ExecStart = "${pkgs.restic}/bin/restic --no-cache -r ${repo} -p %d/password forget --prune --keep-daily 7 --keep-weekly 4 --keep-monthly 4";
      PrivateNetwork = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ repo ];
    };
  };
}
