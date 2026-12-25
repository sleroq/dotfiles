# Only fetch the public kernel inputs, not the host's private or local flakes.
let
  inherit (builtins.fromJSON (builtins.readFile ../../flake.lock)) nodes;
  jovian = builtins.fetchTree nodes.jovian.locked;
  pkgs = import (builtins.fetchTree nodes.nixpkgs-slekek.locked) {
    system = "x86_64-linux";
    overlays = [ (import "${jovian}/overlay.nix") ];
  };
in
{
  kernel = pkgs.jovianPackages.linux;
  inherit (pkgs) attic-client;
}
