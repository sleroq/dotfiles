{
  pkgs,
  self,
  inputs',
  config,
  lib,
  opts,
  ...
}:

let
  curlCaBundle = "/etc/ssl/certs/curl-ca-bundle.crt";
  darwin-aliases = {
    nix-switch = "nh darwin switch --hostname portable";
  };
in
{
  imports = [
    ../shared/git.nix
    ../modules/ast-grep.nix
    (import ../shared/shell.nix {
      inherit
        pkgs
        self
        lib
        config
        ;
      enableSshAuthSocket = false;
      extraAliases = darwin-aliases;
    })
  ];

  home = {
    inherit (opts) username;
    homeDirectory = "/Users/${opts.username}"; # TODO: is this needed?
    stateVersion = "25.05";
    packages = with pkgs; [
      (pkgs.writeShellScriptBin "tailscale" ''
        exec /Applications/Tailscale.app/Contents/MacOS/Tailscale "$@"
      '')
      nerd-fonts.jetbrains-mono
      inputs'.agenix.packages.default
      (callPackage ../../packages/rift.nix { })
      ffmpeg
      rsync
      wget
      uv
      dust
      ollama
      moonlight-qt
      scrcpy
      typst
      zig
      zls
    ];
    sessionPath = [
      "$HOME/.orbstack/bin"
      "/Applications/Obsidian.app/Contents/MacOS"
    ];
  };

  programs.zsh.profileExtra = ''
    source "$HOME/.orbstack/shell/init.zsh" 2>/dev/null || :
  '';

  # TODO: Move to the system config?
  home.sessionVariables = {
    SSL_CERT_FILE = curlCaBundle;
    NH_DARWIN_FLAKE = opts.flakeRoot;
    DOCKER_DEFAULT_PLATFORM = "linux/amd64";
  };

  age = {
    # macOS purges DARWIN_USER_TEMP_DIR, agenix's default, leaving dangling links.
    # Keep both the generation store and its current-generation link in state.
    secretsDir = "${config.xdg.stateHome}/agenix";
    secretsMountPoint = "${config.xdg.stateHome}/agenix.d";
    secrets.ssh-config = {
      file = ../secrets/ssh-config;
      path = "${config.home.homeDirectory}/.ssh/config";
    };
  };

  # Remove agenix#308's Crashed=false default (which restarts successful jobs).
  # PathState on the destination did not detect deletion of its symlink target.
  launchd.agents."activate-agenix".config.KeepAlive = lib.mkForce {
    SuccessfulExit = false;
  };

  sleroq.neovim = {
    enable = true;
    default = true;
  };

  myHome = {
    astGrep.enable = true;

    editors = {
      # vscode.enable = true;
      zed = {
        enable = true;
        package = null;
      };
    };

    development = {
      enable = true;
      enableBrew = true;
      darwinMagicShit = true;
    };

    programs = {
      antigravity.enable = true;
      hammerspoon.enable = true;
      herdr.enable = true;
      himalaya.enable = true;
      rcmd.enable = true;
      rex.enable = true;
      pi.enable = true;
      pi.cloudflare.enable = true;
      pi.webSearch.provider = "radius";
      opencode.enable = true;
      # mpv.enable = true; # waiting for fix
      ghostty.enable = true;
    };
  };

}
