# This direcotry is meant for configurations relevant on every host

{
  pkgs,
  inputs,
  inputs',
  lib,
  config,
  self,
  ...
}:

{
  imports = [
    inputs.luciole.homeModules.default
    ./git.nix
    ./theming.nix
    ./wms.nix
    (import ../shared/shell.nix {
      inherit
        pkgs
        self
        lib
        config
        ;
      enableSshAuthSocket = true;
    })
    ./scripts.nix
  ];

  home.username = "sleroq";
  home.homeDirectory = "/home/sleroq";
  home.stateVersion = "22.11";

  age.secrets.ssh-config = {
    file = ../secrets/ssh-config;
    path = ".ssh/config";
  };

  sleroq.neovim = {
    enable = true;
    enableNeovide = true;
    default = true;
  };

  myHome = {
    wms.wayland = {
      enable = true;
      hyprland.enable = true;
    };

    programs = {
      helium.enable = true;
      remmina.enable = lib.mkDefault true;

      mpv.enable = true;
      kitty = {
        enable = true;
        default = true;
      };
    };

    development = {
      enable = true;
    };

    astGrep.enable = lib.mkDefault true;
  };

  programs.luciole = {
    enable = true;
    settings.browser = {
      always_show_tab_bar = false;
      center_tabs = true;
      corner_radius_scale = 0.0;
      reduce_animations = true;
      remember_folder_views = true;
      show_hidden = true;
      view_mode = "grid";
    };
  };

  xdg.configFile."luciole/colors.toml".text = ''
    [colors]
    outline_variant = "#00000000"
  '';

  home.packages = with pkgs; [
    # monero-gui
    # signal-desktop
    legcord

    # teamspeak6-client
    syncplay

    # krita
    # libreoffice-fresh
    xournalpp
    picard # music tagger

    # obsidian
    qbittorrent
    thunderbird

    keepassxc

    p7zip
    unzip
    nomacs # Image viewer

    # CLI
    # rclone
    gdb
    ffmpeg

    # Remote stuff
    # bore-cli
    # nomachine-client
    # rustdesk
    # vial
    inputs'.agenix.packages.default
  ];

  xsession.enable = true;

  services.syncthing.enable = true;

  programs.home-manager.enable = true;
}
