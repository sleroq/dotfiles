{
  pkgs,
  inputs',
  config,
  lib,
  ...
}:
let
  cfg = config.cumserver.caddy;
  tailnet = import ../../../shared/secrets/tailnet.nix;
  adminHost = "cumserver-prod.tail104b6.ts.net";
in
{
  options.cumserver.caddy.enable = lib.mkEnableOption "Caddy";

  # TODO: Solve {"level":"warn","ts":1756318480.6253746,"logger":"caddyfile","msg":"Unnecessary header_up X-Forwarded-For: the reverse proxy's default behavior is to pass headers to the upstream"}

  config = lib.mkIf cfg.enable {
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [
      80
      443
    ];
    # Let Caddy obtain the machine's HTTPS certificate from tailscaled.
    systemd.services.tailscaled.environment.TS_PERMIT_CERT_UID = "caddy";

    services.caddy = {
      enable = true;
      package = pkgs.caddy.withPlugins {
        plugins = [ "github.com/mholt/caddy-l4@v0.1.3" ];
        hash = "sha256-kQXG/LLA+PDQTq25U/h+aG02xvqRt/j+F1nNny7CRu8=";
      };
      email = "admin@sleroq.link";
      globalConfig = ''
        layer4 {
          udp/:443 {
            route {
              proxy udp/127.0.0.1:${toString config.cumserver.trusttunnel.port}
            }
          }
        }

        servers {
          protocols h1 h2
          listener_wrappers {
            layer4 {
              @trusttunnel tls sni ${config.cumserver.trusttunnel.domain}
              route @trusttunnel {
                proxy tcp/127.0.0.1:${toString config.cumserver.trusttunnel.port}
              }
            }
            tls
          }
        }
      '';
      virtualHosts = {
        "http://cumserver-prod".extraConfig = ''
          # Port 80 also serves public sites. Never trust the Host header alone.
          @admins remote_ip ${tailnet.portable} ${tailnet.desktop}
          handle @admins {
            redir /admin https://${adminHost}/admin/
            redir /admin/* https://${adminHost}{uri}
            # Translate only the matching origin; Celine rejects other origins.
            reverse_proxy 127.0.0.1:7766 {
              header_up Host 127.0.0.1:7766
              header_up Origin ^http://cumserver-prod$ http://127.0.0.1:7766
            }
          }
          handle {
            respond 403
          }
        '';
        "${adminHost}".extraConfig = ''
          tls {
            get_certificate tailscale
          }
          @admins remote_ip ${tailnet.portable} ${tailnet.desktop}
          handle @admins {
            redir / /admin/
            reverse_proxy /admin/* 127.0.0.1:8318
          }
          handle {
            respond 403
          }
        '';
        "cum.army" = {
          serverAliases = [ "www.cum.army" ];
          extraConfig = ''
            root * ${inputs'.cum-army.packages.default}
            encode zstd gzip

            # Shortcut for fauna pic to avoid /u/
            redir /fauna /u/fauna-final.png 308

            handle /_cumcraft-origin/status/data.json {
              root * /var/lib/cumcraft-status
              rewrite * /data.json
              header Cache-Control "no-cache"
              file_server
            }

            handle_path /_cumcraft-origin/* {
              reverse_proxy 127.0.0.1:8101
            }

            file_server

            ${lib.optionalString config.cumserver.zipline.enable ''
              handle_errors {
                @notfound expression {http.error.status_code} == 404
                handle @notfound {
                  reverse_proxy localhost:${toString config.cumserver.zipline.port}
                }
              }''}
          ''; # TODO: This can probably be moved to zipline server and simplified
        };

        "bayan.cum.army".extraConfig = ''
          handle /v1/bayan {
            reverse_proxy 127.0.0.1:8787
          }
          handle {
            respond 404
          }
        '';

        "reactor.cum.army".extraConfig = ''
          handle /v1/reactor {
            reverse_proxy 127.0.0.1:8788
          }
          handle {
            respond 404
          }
        '';

        "edge.cum.army" = {
          extraConfig = ''
            root * ${inputs'.cum-army.packages.default}
            encode zstd gzip
            file_server
          '';
        };

        "div.cum.army" = {
          extraConfig = ''
            root * ${inputs'.cum-army.packages.default}
            encode zstd gzip
            file_server
          '';
        };
      };
    };

    networking.firewall.allowedTCPPorts = [
      80
      443
    ];
  };
}
