# Only fetch the public Jovian inputs, not the host’s private or local flakes.
let
  inherit (builtins.fromJSON (builtins.readFile ../../flake.lock)) nodes;
  jovian = builtins.fetchTree nodes.jovian.locked;
  pkgs = import (builtins.fetchTree nodes.nixpkgs-slekek.locked) {
    system = "x86_64-linux";
    overlays = [ (import "${jovian}/overlay.nix") ];
  };
  native = pkgs.jovianPackages;
  compat = pkgs.pkgsi686Linux.jovianPackages;
in
{
  inherit (pkgs) attic-client;
  kernel = native.linux;
  kernel-config = native.linux.configfile;
  inherit (native)
    mesa-radv
    mesa-radeonsi
    gamescope
    gamescope-wsi
    pipewire
    wireplumber
    mangohud
    inputplumber
    scx-scheds
    vpower
    cecd
    dmemcg-booster
    ;
  mesa-radv32 = compat.mesa-radv;
  mesa-radeonsi32 = compat.mesa-radeonsi;
  gamescope-wsi32 = compat.gamescope-wsi;
}
