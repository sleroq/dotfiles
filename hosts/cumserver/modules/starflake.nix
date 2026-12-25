{
  config,
  inputs,
  inputs',
  lib,
  secrets,
  ...
}:
{
  # Keep the unpublished controller source available for future host evaluations.
  # TODO: remove this once the controller is published.
  system.extraDependencies = [ inputs.starflake.outPath ];

  age.secrets = {
    celineEnv.file = ../secrets/celineEnv;
    bayanEnv = {
      owner = "bayan";
      group = "bayan";
      file = ../secrets/bayanEnv;
    };
    spoiler-imagesEnv = {
      owner = "spoiler-images";
      group = "spoiler-images";
      file = ../secrets/spoilerImagesEnv;
    };
  };

  services.starflake = {
    enable = true;

    deployments = {
      cumcraft-website = {
        source = {
          url = "github:Teto-Industries/cumcraft/main";
          package = "website";
        };
        runtime.exec = [
          "bin/cumcraft-website"
          "--host"
          "127.0.0.1"
          "--port"
          "8101"
        ];
        health.checks.http.url = "http://127.0.0.1:8101/";
        poll.interval = "10m";
      };

      celine = {
        source.url = "github:sleroq/celine/master";
        build.allowLocalBuild = false;
        runtime = {
          exec = [ "bin/celine" ];
          environment.CELINE_DATA_DIR = "/var/lib/celine";
          environmentFiles = [ config.age.secrets.celineEnv.path ];
        };
        state.dataDir = "/var/lib/celine";
        health.checks.http.url = "http://127.0.0.1:7766/api/state";
        poll.interval = "10m";
        update.retainGenerations = 3;
      };

      reactor = {
        source = {
          url = "github:sleroq/reactor/main";
          package = "default";
        };
        initialPackage = inputs'.reactor.packages.default;
        build.allowLocalBuild = false;
        runtime = {
          exec = [ "bin/reactor" ];
          user = "reactor";
          group = "reactor";
          environment = {
            REACTOR_SESSION_DIR = "/var/lib/reactor";
            REACTOR_HEALTH_ADDR = "127.0.0.1:2114";
            REACTOR_STATS_ADDR = "127.0.0.1:8788";
          };
          environmentFiles = [ config.age.secrets.reactorEnv.path ];
        };
        state.dataDir = "/var/lib/reactor";
        health = {
          checks.http.url = "http://127.0.0.1:2114/healthz";
          timeout = "5m";
        };
        poll.interval = "10m";
        update.retainGenerations = 3;
      };

      spoiler-images = {
        source.url = "github:sleroq/spoiler-images/master";
        runtime = {
          exec = [ "bin/spoiler-images" ];
          user = "spoiler-images";
          group = "spoiler-images";
          environmentFiles = [ config.age.secrets.spoiler-imagesEnv.path ];
        };
        state.dataDir = "/var/lib/spoiler-images";
        initialPackage = inputs'.spoiler-images.packages.default;
        poll.interval = "10m";
      };

      bayan = {
        source.url = "github:sleroq/bayan/main";
        # CI publishes this exact flake package to the trusted Bayan cache.
        build.allowLocalBuild = false;
        runtime = {
          exec = [ "bin/bayan" ];
          user = "bayan";
          group = "bayan";
          environment = {
            BAYAN_STATS_ADDR = "127.0.0.1:8787";
            METRICS_ADDR = "127.0.0.1:2113";
            OTEL_EXPORTER_OTLP_ENDPOINT = "http://127.0.0.1:4318";
            OTEL_SERVICE_NAME = "bayan";
          };
          environmentFiles = [ config.age.secrets.bayanEnv.path ];
        };
        state.dataDir = "/var/lib/bayan";
        health.checks.http.url = "http://127.0.0.1:2113/healthz";
        # The installed input predates the upstream vendorHash fix.
        initialPackage = inputs'.bayan.packages.default.overrideAttrs (_: {
          vendorHash = "sha256-xmunloo879R+BJHcbHOSoWgU9dCc0esDSGj5/QqSzao=";
        });
        poll.interval = "10m";
        update.retainGenerations = 3;
      };
    };
  };

  systemd.services.starflake-app-reactor = {
    startLimitIntervalSec = 600;
    startLimitBurst = 5;
  };

  users.users = {
    reactor = {
      uid = 988;
      isSystemUser = true;
      group = "reactor";
      home = "/var/lib/reactor";
      createHome = true;
    };
    bayan = {
      isSystemUser = true;
      group = "bayan";
      home = "/var/lib/bayan";
    };
    spoiler-images = {
      isSystemUser = true;
      group = "spoiler-images";
    };
  };
  users.groups.reactor.gid = 986;
  users.groups.bayan = { };
  users.groups.spoiler-images = { };

  users.groups.restic-backups.members = [ "bayan" ];
  users.groups.restic-s3-backups.members = [ "bayan" ];
  services.restic.backups.bayan = {
    user = "bayan";
    repository = "s3:https://b9b008414ac92325dff304821d2a0a2c.eu.r2.cloudflarestorage.com/bots-backups";
    passwordFile = config.age.secrets.resticBackupsPassword.path;
    environmentFile = config.age.secrets.resticS3Keys.path;
    initialize = true;
    paths = [ "/var/lib/bayan" ];
    exclude = [ "**/*.log" ];
    timerConfig = {
      OnCalendar = "03:35";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  services.prometheus.scrapeConfigs = lib.mkIf config.cumserver.monitoring.enable [
    {
      job_name = "starflake";
      static_configs = [
        { targets = [ "127.0.0.1:${toString config.services.starflake.metrics.port}" ]; }
        {
          targets = [ "div.tail104b6.ts.net:9599" ];
          labels.instance = "div";
        }
        {
          targets = [ "${secrets.roundyAddress}:9599" ];
          labels.instance = "roundy";
        }
      ];
    }
  ];
}
