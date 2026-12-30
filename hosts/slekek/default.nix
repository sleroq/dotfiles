{
  config,
  inputs,
  lib,
  pkgs,
  username,
  ...
}:
let
  cfg = config.slekek;
  tailnet = import ../../shared/secrets/tailnet.nix;
  authorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDSh54pu9bAH8DFBKPtswFJzevCft+gHZStJQ0trYGoj sleroq@cum.army"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK72BBTnP5Os5ZQfS1BuigNzWMqNFl7lgUH4CJq1bl9P cantundo@pm.me"
  ];
  chargeLimit = if cfg.serverMode then "50" else "80";
in
{
  imports = [
    ./disk-config.nix
    ./display-peek.nix
    ./minecraft-tunnel.nix
  ];

  options.slekek.serverMode = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Run slekek as a headless 24/7 Cumcraft server instead of handheld Steam Deck mode.";
  };

  config = lib.mkMerge [
    {
      jovian.devices.steamdeck = {
        enable = true;
        autoUpdate = false;
        enableFwupdBiosUpdates = true;
      };

      boot = {
        loader.systemd-boot = {
          enable = true;
          configurationLimit = 10;
        };
        loader.efi.canTouchEfiVariables = true;
        tmp.cleanOnBoot = true;
        kernelModules = [ "tcp_bbr" ];
        kernel.sysctl = {
          "net.core.default_qdisc" = "fq";
          "net.ipv4.tcp_congestion_control" = "bbr";
        };
      };

      age.secrets = {
        wifiEnv.file = ./secrets/wifiEnv.age;
        slekekMetricsPassword.file = ../../shared/secrets/slekekMetricsPassword;
      };

      networking = {
        hostName = "slekek";
        networkmanager = {
          enable = true;
          wifi.powersave = false;
          unmanaged = [ "interface-name:tailscale0" ];
          ensureProfiles = {
            environmentFiles = [ config.age.secrets.wifiEnv.path ];
            profiles.home-wifi = {
              connection = {
                id = "teto-factory-69-5G";
                type = "wifi";
                autoconnect = true;
              };
              wifi = {
                mode = "infrastructure";
                ssid = "teto-factory-69-5G";
              };
              wifi-security = {
                key-mgmt = "wpa-psk";
                psk = "$HOME_WIFI_PSK";
              };
              ipv4.method = "auto";
              ipv6.method = "auto";
            };
          };
        };
        firewall = {
          enable = true;
          trustedInterfaces = [ "tailscale0" ];
          allowedTCPPorts = [
            22
            25565
            8100
          ];
          allowedUDPPorts = [ config.services.tailscale.port ];
        };
      };

      services = {
        openssh = {
          enable = true;
          openFirewall = false;
          settings = {
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
          };
        };
        tailscale.enable = true;
        fstrim.enable = true;
        journald.settings.Journal.SystemMaxUse = "200M";
        udev.extraRules = ''
          ACTION=="add|change", SUBSYSTEM=="hwmon", ATTR{name}=="steamdeck_hwmon", ATTR{max_battery_charge_level}="${chargeLimit}"
        '';
        alloy = {
          enable = true;
          extraFlags = [
            "--server.http.listen-addr=127.0.0.1:12345"
            "--disable-reporting"
          ];
        };
      };

      systemd.services.alloy.serviceConfig.LoadCredential = [
        "metrics-password:${config.age.secrets.slekekMetricsPassword.path}"
      ];

      environment.etc."alloy/config.alloy".text = ''
        prometheus.exporter.unix "slekek" {
          enable_collectors = ["systemd", "processes", "drm"]
        }

        discovery.relabel "slekek" {
          targets = prometheus.exporter.unix.slekek.targets

          rule {
            target_label = "job"
            replacement = "node"
          }
          rule {
            target_label = "instance"
            replacement = "Slekek"
          }
          rule {
            target_label = "node_name"
            replacement = "Slekek"
          }
          rule {
            target_label = "node_type"
            replacement = "remote"
          }
        }

        prometheus.scrape "slekek" {
          targets = discovery.relabel.slekek.output
          scrape_interval = "60s"
          forward_to = [prometheus.remote_write.cumserver.receiver]
        }

        ${lib.optionalString cfg.serverMode ''
          prometheus.scrape "fabric" {
            targets = [{
              __address__ = "127.0.0.1:25585",
              job = "fabric",
              instance = "Slekek",
            }]
            scrape_interval = "30s"
            forward_to = [prometheus.remote_write.cumserver.receiver]
          }
        ''}

        prometheus.remote_write "cumserver" {
          endpoint {
            url = "https://cum.army/api/v1/write"
            basic_auth {
              username = "slekek"
              password_file = sys.env("CREDENTIALS_DIRECTORY") + "/metrics-password"
            }
          }
        }
      '';

      time.timeZone = "Europe/Moscow";
      i18n.defaultLocale = "en_US.UTF-8";

      users.users = {
        root.openssh.authorizedKeys.keys = authorizedKeys;
        ${username} = {
          isNormalUser = true;
          extraGroups = [
            "wheel"
            "networkmanager"
            "video"
            "input"
            "gamemode"
          ];
          openssh.authorizedKeys.keys = authorizedKeys;
        };
      };
      security.sudo.wheelNeedsPassword = false;

      nixpkgs.config.allowUnfree = true;

      environment.systemPackages = with pkgs; [
        btop
        curl
        dust
        gitMinimal
        htop
        mcrcon
        neovim
        rsync
        tailscale
        tmux
        zstd
      ];

      zramSwap = {
        enable = true;
        algorithm = "lz4";
      };

      nix = {
        settings = {
          auto-optimise-store = true;
          experimental-features = [
            "nix-command"
            "flakes"
          ];
          max-jobs = 2;
        };
        gc = {
          automatic = true;
          dates = "weekly";
          options = "--delete-older-than 14d";
        };
      };

      specialisation.handheld.configuration = {
        system.nixos.tags = [ "handheld" ];
        slekek.serverMode = lib.mkForce false;
      };

      system.stateVersion = "26.05";
    }

    (lib.mkIf cfg.serverMode {
      systemd.targets = {
        sleep.enable = false;
        suspend.enable = false;
        hibernate.enable = false;
        hybrid-sleep.enable = false;
      };

      age.secrets = {
        cumcraftEasyAuthPassword = {
          file = ../cumserver/secrets/cumcraftEasyAuthPassword;
          owner = "minecraft";
        };
        cumcraftRepoPassword = {
          file = ../../shared/secrets/cumcraftRepoPassword.age;
          owner = "cumcraft-backup";
        };
        cumcraftRestEnv.file = ../../shared/secrets/cumcraftRestEnv.age;
      };

      users.groups.cumcraft-backup = { };
      users.users.cumcraft-backup = {
        isSystemUser = true;
        group = "cumcraft-backup";
      };

      services.cumcraft = {
        enable = true;
        easyAuth.passwordFile = config.age.secrets.cumcraftEasyAuthPassword.path;
        bluemap = {
          enable = true;
          livePlayers = true;
        };
      };

      services.minecraft-servers.servers.cum = {
        jvmOpts = lib.mkForce (
          lib.concatStringsSep " " [
            "-Xms4G"
            "-Xmx8G"
            "-XX:MaxDirectMemorySize=1G"
            "-XX:MaxMetaspaceSize=512M"
            "-XX:+UseG1GC"
            "-XX:+ParallelRefProcEnabled"
            "-XX:MaxGCPauseMillis=200"
            "-XX:+UnlockExperimentalVMOptions"
            "-XX:+DisableExplicitGC"
            "-XX:G1NewSizePercent=30"
            "-XX:G1MaxNewSizePercent=40"
            "-XX:G1HeapRegionSize=8M"
            "-XX:G1ReservePercent=20"
            "-Dfabric.modsFolder=.cumcraft-mods"
          ]
        );
        serverProperties = {
          enable-rcon = true;
          "rcon.password" = "localbackup";
          "rcon.port" = 25576;
        };
        extraStartPre = lib.mkAfter ''
          install -CDm 0644 ${../cumserver/modules/bluemap-world.conf} config/bluemap/maps/world.conf
        '';
      };

      systemd.services.minecraft-server-cum = {
        restartTriggers = [ config.age.secrets.cumcraftEasyAuthPassword.file ];
        serviceConfig = {
          TimeoutStopSec = lib.mkForce "120s";
          # Leave 4 GiB above the heap for native memory and cache. Swap is RAM-backed.
          MemoryLow = "8G";
          MemoryMax = "12G";
          MemorySwapMax = "1G";
          TasksMax = 2048;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ReadWritePaths = [ "/srv/minecraft/cum" ];
          # FRP, Alloy and local RCON use loopback. Keep public HTTPS for Mojang and skins.
          IPAddressDeny = [
            "10.0.0.0/8"
            "172.16.0.0/12"
            "192.168.0.0/16"
            "100.64.0.0/10"
            "link-local"
            "multicast"
            "fc00::/7"
          ];
          # Tailscale's local DNS proxies, not individual peers.
          IPAddressAllow = [
            "100.100.100.100/32"
            "fd7a:115c:a1e0::53/128"
          ];
        };
      };

      # Java also creates owner-only files. Refresh read ACLs as the game owner,
      # without giving Restic group write access or DAC override privileges.
      systemd.services.cumcraft-backup-access = {
        serviceConfig = {
          Type = "oneshot";
          User = "minecraft";
          ExecStart = [
            "${pkgs.acl}/bin/setfacl -m u:cumcraft-backup:x /srv/minecraft"
            "${pkgs.acl}/bin/setfacl -R -P -m u:cumcraft-backup:rX /srv/minecraft/cum"
          ];
        };
      };
      systemd.services.restic-backups-minecraft = {
        onSuccess = [ "cumcraft-backup-freshness.service" ];
        # Minecraft can replace owner-only files even after save-off. On an
        # incomplete snapshot (Restic exit 3), repeat the flush and ACL refresh
        # once. The second pass can reuse the data already uploaded.
        startLimitIntervalSec = 5 * 3600; # Covers two full backup timeouts.
        startLimitBurst = 2;
        serviceConfig = {
          RestartForceExitStatus = "3";
          RestartSec = "10s";
          # Bound the oneshot even if the desktop goes offline mid-upload.
          # ExecStopPost still resumes saves on timeout or a failed backup.
          TimeoutStartSec = "2h";
          StateDirectory = "cumcraft-backup";
          StateDirectoryMode = "0700";
          ExecStartPost = "${pkgs.coreutils}/bin/touch /var/lib/cumcraft-backup/last-success";
          # Wait for the repository before suspending saves. The flush replaces
          # level.dat with a mode-0600 file, so refresh ACLs only afterwards.
          ExecStart = lib.mkBefore [
            (pkgs.writeShellScript "cumcraft-save" ''
              if systemctl is-active --quiet minecraft-server-cum.service; then
                touch "$RUNTIME_DIRECTORY/saves-paused" || exit 1
                ${pkgs.coreutils}/bin/timeout 120s ${pkgs.mcrcon}/bin/mcrcon -H 127.0.0.1 -P 25576 -p localbackup "save-off" "save-all flush"
              fi
            '')
            "+${pkgs.systemd}/bin/systemctl start cumcraft-backup-access.service"
          ];
          ProtectSystem = "strict";
          ProtectHome = true;
          NoNewPrivileges = true;
          UMask = "0077";
        };
      };

      # Alloy reports failed units to Grafana's host-systemd-failed alert.
      systemd.services.cumcraft-backup-freshness = {
        description = "Check for a successful Minecraft backup in the last 36 hours";
        startAt = "hourly";
        serviceConfig = {
          Type = "oneshot";
          User = "cumcraft-backup";
          ProtectSystem = "strict";
          PrivateNetwork = true;
          NoNewPrivileges = true;
        };
        script = ''
          stamp=/var/lib/cumcraft-backup/last-success
          if [[ ! -f $stamp ]] || (( $(date +%s) - $(stat -c %Y "$stamp") >= 36 * 3600 )); then
            echo "No successful Minecraft backup in the last 36 hours" >&2
            exit 1
          fi
        '';
      };

      services.restic.backups.minecraft = {
        user = "cumcraft-backup";
        repository = "rest:http://${tailnet.desktop}:8040/cumcraft/";
        passwordFile = config.age.secrets.cumcraftRepoPassword.path;
        environmentFile = config.age.secrets.cumcraftRestEnv.path;
        initialize = true;
        paths = [ "/srv/minecraft/cum" ];
        exclude = [
          "logs"
          "crash-reports"
          "hs_err_pid*.log"
          # Generated map data, including SQLite WAL and shared memory files.
          "**/DistantHorizons.sqlite*"
          "**/vss-lod"
        ]
        ++ map (path: "/srv/minecraft/cum/${path}") [
          "bluemap"
          "cache"
          "libraries"
          "versions"
          ".fabric/processedMods"
          ".lss/sqlite-runtime"
          ".sable/natives"
          ".mixin.out"
          "config/spark/tmp"
          "usercache.json"
          "world/session.lock"
          "world/level[0-9]*.dat"
        ];
        timerConfig = {
          OnCalendar = "03:30";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
        backupCleanupCommand = ''
          if [ -f "$RUNTIME_DIRECTORY/saves-paused" ] && systemctl is-active --quiet minecraft-server-cum.service; then
            ${pkgs.coreutils}/bin/timeout 30s ${pkgs.mcrcon}/bin/mcrcon -H 127.0.0.1 -P 25576 -p localbackup "save-on"
          fi
        '';
      };
    })

    (lib.mkIf (!cfg.serverMode) {
      jovian.steam = {
        enable = true;
        autoStart = true;
        user = username;
        desktopSession = "plasma";
      };

      services.desktopManager.plasma6.enable = true;
      services.gvfs.enable = true;
      environment.plasma6.excludePackages = with pkgs.kdePackages; [
        dolphin
        dolphin-plugins
      ];
      environment.systemPackages = [
        pkgs.moonlight-qt
        inputs.luciole.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];
      xdg.mime.defaultApplications."inode/directory" = [ "dev.noctalia.luciole.desktop" ];
    })
  ];
}
