{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cumserver.monitoring;
  cumcraftStatus = pkgs.buildGoModule {
    pname = "cumcraft-status";
    version = "1";
    src = ./cumcraft-status;
    vendorHash = null;
    meta.mainProgram = "cumcraft-status";
  };
  # Drop this override once nixpkgs includes the Infinity security fix.
  infinityPlugin =
    let
      version = "4.1.9";
    in
    pkgs.grafanaPlugins.yesoreyeram-infinity-datasource.overrideAttrs {
      inherit version;
      src = pkgs.fetchurl {
        url = "https://grafana.com/api/plugins/yesoreyeram-infinity-datasource/versions/${version}/download?os=linux&arch=amd64";
        name = "yesoreyeram-infinity-datasource-${version}-linux-amd64.zip";
        hash = "sha256-t9nnIZ4m9lXJsD3BnD1YvSxCQ8W2A5VtqzTBwpnDy+Q=";
      };
    };
in
{
  imports = [
    ./alerts.nix
    ./kopoka.nix
  ];

  options.cumserver.monitoring = {
    enable = lib.mkEnableOption "Monitoring";
    grafanaPasswordPath = lib.mkOption {
      type = lib.types.path;
      description = "Path to the Grafana password file";
    };
    localNodeName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      description = "Display name for the local monitoring node";
    };
    navidrome = {
      address = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Address of a remote Navidrome metrics endpoint (host:port)";
      };
      metricsPath = lib.mkOption {
        type = lib.types.str;
        default = "/metrics";
        description = "Path of the remote Navidrome metrics endpoint";
      };
      nodeName = lib.mkOption {
        type = lib.types.str;
        default = "Navidrome";
        description = "Display name for the remote Navidrome instance";
      };
    };
    remoteNodes = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Name of the remote node";
            };
            address = lib.mkOption {
              type = lib.types.str;
              description = "Address of the remote node (IP:PORT)";
            };
            scrapeNode = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Scrape the remote node exporter";
            };
            podmanAddress = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Address of the remote Podman exporter (host:port)";
            };
            username = lib.mkOption {
              type = lib.types.str;
              default = "prometheus";
              description = "Username for basic auth";
            };
            passwordPath = lib.mkOption {
              type = lib.types.nullOr lib.types.path;
              default = null;
              description = "Path to the password file for basic auth";
            };
            enableTLS = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Enable TLS encryption";
            };
            tlsInsecure = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Skip TLS certificate verification";
            };
          };
        }
      );
      default = [ ];
      description = "List of remote nodes to monitor";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.services.caddy.enable;
        message = "Caddy has to be enabled for Grafana to work";
      }
    ];

    users.groups.cumcraft-status = { };
    users.users.cumcraft-status = {
      isSystemUser = true;
      group = "cumcraft-status";
    };
    systemd.services.cumcraft-status = {
      description = "Publish the public Cumcraft status snapshot";
      after = [ "prometheus.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "cumcraft-status";
        StateDirectory = "cumcraft-status";
        WorkingDirectory = "/var/lib/cumcraft-status";
        ExecStart = lib.getExe cumcraftStatus;
      };
    };
    systemd.timers.cumcraft-status = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "minutely";
        AccuracySec = "1s";
      };
    };

    systemd.tmpfiles.rules = [
      "d ${config.services.grafana.dataDir} 0700 grafana grafana -"
      "d ${config.services.grafana.dataDir}/plugins 0750 grafana grafana -"
      "L+ ${config.services.grafana.dataDir}/plugins/yesoreyeram-infinity-datasource - - - - ${infinityPlugin}"
    ];

    services = {
      alloy = {
        enable = true;
        extraFlags = [
          "--server.http.listen-addr=127.0.0.1:12345"
          "--disable-reporting"
        ];
      };
      grafana = {
        enable = true;
        settings = {
          server = {
            http_addr = "127.0.0.1";
            http_port = 3200;
            root_url = "https://cum.army/grafana/";
          };
          security = {
            admin_user = "sleroq";
            admin_password = "$__file{${cfg.grafanaPasswordPath}}";
            secret_key = "$__file{${cfg.grafanaPasswordPath}}";
          };
        };
        provision = {
          enable = true;
          datasources.settings = {
            apiVersion = 1;
            datasources = [
              {
                name = "Agent Jobs History";
                uid = "AgentJobsHistory";
                type = "yesoreyeram-infinity-datasource";
                access = "proxy";
                url = "http://div.tail104b6.ts.net:8790";
                jsonData = {
                  url = "http://div.tail104b6.ts.net:8790";
                  allowedHosts = [ "http://div.tail104b6.ts.net:8790" ];
                };
              }
              {
                name = "Loki";
                type = "loki";
                uid = "Loki1";
                url = "http://127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port}";
                jsonData = {
                  manageAlerts = false;
                  derivedFields = [
                    {
                      datasourceUid = "Tempo1";
                      matcherRegex = "\"trace_id\":\"([0-9a-f]+)\"";
                      name = "TraceID";
                      # Escape the Grafana variable through datasource provisioning.
                      url = "$\${__value.raw}";
                    }
                  ];
                };
              }
              {
                name = "Prometheus";
                type = "prometheus";
                uid = "Prometheus1";
                url = "http://localhost:${toString config.services.prometheus.port}";
                jsonData = {
                  timeInterval = "1m";
                };
              }
            ];
          };
          dashboards.settings = {
            apiVersion = 1;
            providers = [
              {
                name = "dashboards";
                options.path = ./dashboards;
                options.foldersFromFilesStructure = true;
              }
            ];
          };
        };
      };
      prometheus = {
        enable = true;
        listenAddress = "127.0.0.1";
        # Keep enough history for troubleshooting without filling the root disk.
        extraFlags = [
          "--web.enable-remote-write-receiver"
          "--storage.tsdb.retention.time=90d"
          "--storage.tsdb.retention.size=24GB"
        ];
        scrapeConfigs = [
          {
            job_name = "prometheus";
            static_configs = [ { targets = [ "127.0.0.1:9090" ]; } ];
          }
          {
            job_name = "node-local";
            static_configs = [ { targets = [ "127.0.0.1:9100" ]; } ];
            relabel_configs = [
              {
                target_label = "job";
                replacement = "node";
              }
              {
                target_label = "instance";
                replacement = cfg.localNodeName;
              }
              {
                target_label = "node_name";
                replacement = cfg.localNodeName;
              }
              {
                target_label = "node_type";
                replacement = "local";
              }
            ];
          }
          {
            job_name = "bayan";
            static_configs = [ { targets = [ "127.0.0.1:2113" ]; } ];
          }
          {
            job_name = "reactor";
            metrics_path = "/metrics";
            static_configs = [ { targets = [ "127.0.0.1:2114" ]; } ];
          }
          {
            job_name = "nerugaysya-bot";
            static_configs = [ { targets = [ "127.0.0.1:2112" ]; } ];
          }
        ]
        ++ lib.optionals (config.cumserver.frp.enable or false) [
          {
            job_name = "frps";
            static_configs = [
              {
                targets = [ "127.0.0.1:${toString config.services.frp.instances.frps.settings.webServer.port}" ];
              }
            ];
          }
        ]
        ++ lib.optionals (config.cumserver.restic.enable or false) [
          {
            job_name = "restic";
            static_configs = [ { targets = [ "127.0.0.1:${toString config.cumserver.restic.port}" ]; } ];
          }
        ]
        ++ lib.optionals (cfg.navidrome.address != null) [
          {
            job_name = "navidrome";
            metrics_path = cfg.navidrome.metricsPath;
            static_configs = [
              {
                targets = [ cfg.navidrome.address ];
                labels.instance = cfg.navidrome.nodeName;
              }
            ];
          }
        ]
        ++ (map (node: {
          job_name = "node-${lib.strings.toLower node.name}";
          static_configs = [
            {
              targets = [ node.address ];
              labels = {
                node_name = node.name;
                node_type = "remote";
              };
            }
          ];
          basic_auth = lib.mkIf (node.passwordPath != null) {
            inherit (node) username;
            password_file = toString node.passwordPath;
          };
          scheme = if node.enableTLS then "https" else "http";
          tls_config = lib.mkIf node.enableTLS {
            insecure_skip_verify = node.tlsInsecure;
          };
          relabel_configs = [
            {
              target_label = "job";
              replacement = "node";
            }
            {
              source_labels = [ "node_name" ];
              target_label = "instance";
              replacement = "\${1}";
            }
          ];
        }) (lib.filter (node: node.scrapeNode) cfg.remoteNodes))
        ++ (map (node: {
          job_name = "podman-${lib.strings.toLower node.name}";
          static_configs = [
            {
              targets = [ node.podmanAddress ];
              labels = {
                node_name = node.name;
                node_type = "remote";
              };
            }
          ];
          relabel_configs = [
            {
              source_labels = [ "node_name" ];
              target_label = "instance";
              replacement = "\${1}";
            }
          ];
        }) (lib.filter (node: node.podmanAddress != null) cfg.remoteNodes));
        exporters = {
          node = {
            enable = true;
            listenAddress = "127.0.0.1";
            enabledCollectors = [
              "systemd"
              "processes"
            ];
          };
        };
      };
      loki = {
        enable = true;
        configuration = {
          server = {
            http_listen_address = "127.0.0.1";
            http_listen_port = 3100;
            grpc_listen_address = "127.0.0.1";
          };
          common = {
            instance_addr = "127.0.0.1";
            ring.kvstore.store = "inmemory";
            replication_factor = 1;
          };
          auth_enabled = false;

          analytics = {
            reporting_enabled = false;
          };

          ingester = {
            lifecycler = {
              address = "127.0.0.1";
              ring = {
                kvstore = {
                  store = "inmemory";
                };
                replication_factor = 1;
              };
            };
          };

          pattern_ingester = {
            enabled = true;
            lifecycler = {
              ring = {
                kvstore = {
                  store = "inmemory";
                };
                replication_factor = 1;
              };
              num_tokens = 128;
              heartbeat_period = "5s";
              heartbeat_timeout = "1m";
              address = "127.0.0.1";
              unregister_on_shutdown = true;
            };
            client_config = {
              pool_config = {
                client_cleanup_period = "15s";
                health_check_ingesters = true;
                remote_timeout = "1s";
              };
              remote_timeout = "5s";
            };
            concurrent_flushes = 32;
            flush_check_period = "1m";
            max_clusters = 300;
            max_eviction_ratio = 0.25;
            connection_timeout = "2s";
            max_allowed_line_length = 3000;
          };

          schema_config = {
            configs = [
              {
                from = "2024-01-01";
                store = "tsdb";
                object_store = "filesystem";
                schema = "v13";
                index = {
                  prefix = "index_";
                  period = "24h";
                };
              }
            ];
          };

          storage_config = {
            tsdb_shipper = {
              active_index_directory = "/var/lib/loki/index";
              cache_location = "/var/lib/loki/index_cache";
            };
            filesystem = {
              directory = "/var/lib/loki/chunks";
            };
          };

          limits_config = {
            allow_structured_metadata = false;
            reject_old_samples = true;
            reject_old_samples_max_age = "168h";
            retention_period = "168h";
          };

          compactor = {
            working_directory = "/var/lib/loki/compactor";
            retention_enabled = true;
            delete_request_store = "filesystem";
          };
        };
      };
      caddy = {
        virtualHosts = {
          "cum.army" = {
            extraConfig = ''
              handle /api/v1/write {
                route {
                  @unsupportedMethod not method POST
                  header @unsupportedMethod Allow POST
                  respond @unsupportedMethod 405
                  basic_auth {
                    import {$METRICS_AUTH_FILE}
                    import {$RU_RELAY_METRICS_AUTH_FILE}
                    import {$SLEKEK_METRICS_AUTH_FILE}
                  }
                  reverse_proxy 127.0.0.1:${toString config.services.prometheus.port} {
                    header_up -Authorization
                  }
                }
              }
              handle /loki/api/v1/push {
                route {
                  @unsupportedMethod not method POST
                  header @unsupportedMethod Allow POST
                  respond @unsupportedMethod 405
                  basic_auth {
                    import {$DIV_LOKI_AUTH_FILE}
                  }
                  reverse_proxy 127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port} {
                    header_up -Authorization
                  }
                }
              }
              handle_path /grafana/* {
                  reverse_proxy 127.0.0.1:3200
              }
            '';
          };
        };
      };
    };

    age.secrets.divLokiCaddyAuth.file = ../../../../shared/secrets/divLokiCaddyAuth;
    age.secrets.metricsRemoteWriteCaddyAuth.file = ../../../../shared/secrets/metricsRemoteWriteCaddyAuth;
    age.secrets.ruRelayMetricsCaddyAuth.file = ../../../../shared/secrets/ruRelayMetricsCaddyAuth;
    age.secrets.slekekMetricsCaddyAuth.file = ../../../../shared/secrets/slekekMetricsCaddyAuth;
    # ExecReload needs both a stable credential path and a refreshed credential mount.
    systemd.services.caddy.environment = {
      DIV_LOKI_AUTH_FILE = "%d/div-loki-auth";
      METRICS_AUTH_FILE = "%d/metrics-auth";
      RU_RELAY_METRICS_AUTH_FILE = "%d/ru-relay-metrics-auth";
      SLEKEK_METRICS_AUTH_FILE = "%d/slekek-metrics-auth";
    };
    systemd.services.caddy.serviceConfig = {
      LoadCredential = [
        "div-loki-auth:${config.age.secrets.divLokiCaddyAuth.path}"
        "metrics-auth:${config.age.secrets.metricsRemoteWriteCaddyAuth.path}"
        "ru-relay-metrics-auth:${config.age.secrets.ruRelayMetricsCaddyAuth.path}"
        "slekek-metrics-auth:${config.age.secrets.slekekMetricsCaddyAuth.path}"
      ];
      RefreshOnReload = "extensions credentials";
    };

    environment.etc."alloy/config.alloy".text = ''
      logging {
        level = "info"
        format = "logfmt"
      }

      livedebugging {
        enabled = true
      }

      // Get hostname for labeling
      local.file "hostname" {
        filename = "/proc/sys/kernel/hostname"
      }

      // Relabeling rules for systemd journal logs
      discovery.relabel "logs_integrations_node_exporter_journal_scrape" {
        targets = []

        rule {
          source_labels = ["__journal__systemd_unit"]
          target_label  = "unit"
        }

        rule {
          source_labels = ["__journal__boot_id"]
          target_label  = "boot_id"
        }

        rule {
          source_labels = ["__journal__transport"]
          target_label  = "transport"
        }

        rule {
          source_labels = ["__journal_priority_keyword"]
          target_label  = "level"
        }
      }

      // Collect systemd journal logs
      loki.source.journal "logs_integrations_node_exporter_journal_scrape" {
        max_age = "24h"
        relabel_rules = discovery.relabel.logs_integrations_node_exporter_journal_scrape.rules
        forward_to = [loki.write.loki.receiver]
      }

      // Discover log files
      local.file_match "logs_integrations_node_exporter_direct_scrape" {
        path_targets = [{
          __address__ = "localhost",
          __path__    = "/var/log/{syslog,messages,*.log}",
          instance    = local.file.hostname.content,
          job         = "integrations/node_exporter",
        }]
      }

      // Collect log files
      loki.source.file "logs_integrations_node_exporter_direct_scrape" {
        targets = local.file_match.logs_integrations_node_exporter_direct_scrape.targets
        forward_to = [loki.write.loki.receiver]
      }

      // Send logs to Loki
      loki.write "loki" {
        endpoint {
          url = "http://127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port}/loki/api/v1/push"
        }
      }
    '';
  };
}
