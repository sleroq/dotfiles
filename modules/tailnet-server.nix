{
  config,
  lib,
  pkgs,
  ...
}:
let
  ports = config.networking.firewall.interfaces.tailscale0.allowedTCPPorts or [ ];
  allowed = lib.unique (config.services.openssh.ports ++ ports);
  nft = lib.getExe pkgs.nftables;
in
{
  # Filter before tailscaled's INPUT accept and before Podman's port DNAT.
  # Keep tailscaled's anti-spoofing and transport rules intact.
  networking.firewall.extraCommands = ''
    ${nft} -f - <<'EOF'
    table inet tailnet_guard
    flush table inet tailnet_guard
    table inet tailnet_guard {
      chain ingress {
        type filter hook prerouting priority mangle; policy accept;
        iifname != "tailscale0" return
        ct state established,related return
        tcp dport { ${lib.concatMapStringsSep ", " toString allowed} } return
        counter drop
      }
    }
    EOF
  '';
  networking.firewall.extraStopCommands = ''
    ${nft} delete table inet tailnet_guard 2>/dev/null || true
  '';
}
