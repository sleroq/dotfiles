{
  description = "Unified NixOS and Home Manager configurations";

  inputs = {
    # these should not be used for any system and just for building. but I'm not verifying that anywhere
    nixpkgs.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.xz";
    tuwunel.url = "github:matrix-construct/tuwunel/v2.1.0";
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";

    ph.url = "github:sleroq/proxy-helper";
    paisa.url = "https://github.com/ananthakumaran/paisa/archive/refs/heads/master.tar.gz";

    easy-hosts.url = "github:tgirlcloud/easy-hosts";

    # Common NixOS flakes
    agenix.url = "github:ryantm/agenix";
    hyprland.url = "github:hyprwm/Hyprland/v0.56.2";
    hyprland.inputs.nixpkgs.follows = "nixpkgs-interplanetary";
    hyprland.inputs.hyprutils.url = "github:hyprwm/hyprutils/v0.14.2";
    hyprland.inputs.xdph.url = "github:hyprwm/xdg-desktop-portal-hyprland/v1.4.1";
    hy3.url = "github:outfoxxed/hy3/hl0.56.0.1";
    hy3.inputs.hyprland.follows = "hyprland";
    dwl.url = "git+https://codeberg.org/dwl/dwl?ref=refs/tags/v0.9";
    dwl.flake = false;
    # Hyprland 0.56 requires Glaze 7; the host provides Glaze 8.
    glaze.url = "github:stephenberry/glaze/v7.2.0";
    glaze.flake = false;

    neovim-nightly-overlay.url = "github:nix-community/neovim-nightly-overlay";

    caelestia_shell-interplanetary.url = "github:caelestia-dots/shell/v2.5.0";
    caelestia_shell-interplanetary.inputs.nixpkgs.follows = "nixpkgs-interplanetary";
    caelestia_shell-interplanetary.inputs.quickshell.url = "git+https://git.outfoxxed.me/quickshell/quickshell?ref=refs/tags/v0.3.2";

    # Per-host nixpkgs pins
    nixpkgs-warsaw.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.xz";
    nixpkgs-ru-relay.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.xz";
    nixpkgs-interplanetary.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.xz";
    nixpkgs-cumserver.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.xz";
    nixpkgs-roundy.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-div.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-portable.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.xz";
    nixpkgs-slekek.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.xz";

    jovian.url = "github:Jovian-Experiments/Jovian-NixOS";
    jovian.inputs.nixpkgs.follows = "nixpkgs-slekek";

    # Interplanetary flakes
    entropy.url = "https://github.com/ergohaven/entropy/archive/refs/tags/v0.7.tar.gz";
    entropy.inputs.nixpkgs.follows = "nixpkgs-interplanetary";
    entropy.inputs.home-manager.follows = "home-manager-interplanetary";

    luciole.url = "https://github.com/noctalia-dev/luciole/archive/refs/tags/v1.0.0.tar.gz";
    luciole.inputs.nixpkgs.follows = "nixpkgs-interplanetary";

    miku-assistant.url = "github:sleroq/miku-assistant";
    miku-assistant.inputs.nixpkgs.follows = "nixpkgs-interplanetary";

    aagl.url = "github:ezKEa/aagl-gtk-on-nix";
    aagl.inputs.nixpkgs.follows = "nixpkgs-interplanetary";

    home-manager-interplanetary.url = "github:nix-community/home-manager";
    home-manager-interplanetary.inputs.nixpkgs.follows = "nixpkgs-interplanetary";

    home-manager-cumserver.url = "github:nix-community/home-manager";
    home-manager-cumserver.inputs.nixpkgs.follows = "nixpkgs-cumserver";

    pi.url = "github:earendil-works/pi/main";
    pi-div.url = "github:earendil-works/pi/v1.10.0";
    llm-agents.url = "github:numtide/llm-agents.nix";

    # HM-related inputs used by home modules
    nix-gaming.url = "github:fufexan/nix-gaming";

    rust-overlay.url = "github:oxalica/rust-overlay";
    rust-overlay.inputs.nixpkgs.follows = "nixpkgs";

    fumo-gateway.url = "github:sleroq/fumo-gateway";

    # Cumserver flakes
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs-cumserver";
    nixos-facter-modules.url = "github:numtide/nixos-facter-modules";
    mailserver.url = "git+https://gitlab.com/simple-nixos-mailserver/nixos-mailserver.git/";
    nix-minecraft.url = "github:Infinidoge/nix-minecraft";
    cumcraft.url = "github:Teto-Industries/cumcraft/main";
    cumcraft.inputs.nixpkgs.follows = "nixpkgs-cumserver";
    cumcraft.inputs.nix-minecraft.follows = "nix-minecraft";
    # FIXME: Maybe use overlays to avoid following everything?
    sleroq-link.url = "github:sleroq/sleroq.link";
    sleroq-link.inputs.nixpkgs.follows = "nixpkgs-cumserver";

    cum-army.url = "github:sleroq/cum.army";
    cum-army.inputs.nixpkgs.follows = "nixpkgs-cumserver";

    reactor.url = "github:sleroq/reactor/feat/stats-and-channel-reactions";

    # Immutable local release until Starflake is published; rooted on cumserver.
    starflake.url = "path:/nix/store/84lc32rxfg3ds4h7q0yvr1q0w9g00zmk-source";
    starflake.inputs.nixpkgs.follows = "nixpkgs-cumserver";

    # Initial Roundy release until its native package is published upstream.
    roundy.url = "path:/nix/store/6g2pvnd4rqc1rjm9v2fli1clx5lg6h91-source";
    roundy.inputs.nixpkgs-stable.follows = "nixpkgs-roundy";

    # Opt-in rehearsal build; never replace the guarded production release with it.
    roundy-test.url = "path:/nix/store/sdhin9fkr9q2l4c03swchl1066zgzrlc-roundy-test-source";
    roundy-test.inputs.nixpkgs-stable.follows = "nixpkgs-roundy";

    zefxi.url = "github:sleroq/zefxi";

    music-link.url = "github:sleroq/music-link";
    # music-link.url = "path:/Users/sleroq/develop/music-link";

    # Keep the flake.lock pin until the legacy binary is replaced and new SIEVE_* credentials are available.
    sieve.url = "git+ssh://git@github.com/sleroq/sieve";

    bayan.url = "github:sleroq/bayan";

    kopoka.url = "github:sleroq/kopoka";

    slusha.url = "github:sleroq/slusha/bun-pi-durable";

    spoiler-images.url = "github:sleroq/spoiler-images";
    spoiler-images.inputs.nixpkgs.follows = "nixpkgs-cumserver";

    nix-darwin.url = "github:nix-darwin/nix-darwin/master";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs-portable";
    determinate.url = "github:DeterminateSystems/determinate";

    home-manager-portable.url = "github:nix-community/home-manager";
    home-manager-portable.inputs.nixpkgs.follows = "nixpkgs-portable";
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.easy-hosts.flakeModule ];

      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];

      perSystem =
        { pkgs, system, ... }:
        {
          packages = {
            agent-jobs = pkgs.callPackage ./packages/agent-jobs { };
          }
          // nixpkgs.lib.optionalAttrs pkgs.stdenv.isLinux (
            let
              stationMini = pkgs.callPackage ./packages/station-mini { };
            in
            {
              agent-sandbox = pkgs.callPackage ./packages/agent-sandbox.nix {
                agent-jobs = self.packages.${system}.agent-jobs;
                pi = inputs.pi.packages.${system}.default;
                fumo-pi = pkgs.callPackage ./packages/fumo-pi.nix {
                  pi = inputs.pi.packages.${system}.default;
                  source = inputs.fumo-gateway;
                };
              };
              station-mini-kmod-uac2 = stationMini.kmodUac2;
              station-mini-tools = stationMini.stationTools;
              station-mini-rootfs = stationMini.rootfs;
              station-mini-ubi = stationMini.ubi;
              station-mini-flash = stationMini.flash;
            }
          );
          checks = nixpkgs.lib.optionalAttrs pkgs.stdenv.isLinux {
            agent-jobs =
              let
                workerPkgs = import inputs.nixpkgs-div { inherit system; };
              in
              import ./tests/agent-jobs.nix {
                pkgs = workerPkgs;
                agent-jobs = workerPkgs.callPackage ./packages/agent-jobs { };
              };
          };
          devShells.default = pkgs.mkShell {
            packages = with pkgs; [
              age
              coreutils
              # Required by the [Nix skill](home/config/agents/skills/nix/SKILL.md).
              nixfmt
              deadnix
              nixf # Provides nixf-tidy
              python3
            ];
          };
        };

      flake.overlays = import ./overlays/default.nix {
        inherit nixpkgs;
        inherit (inputs)
          rust-overlay
          ph
          ;
      };

      flake.homeConfigurations."dev@cumserver" =
        inputs.home-manager-cumserver.lib.homeManagerConfiguration
          {
            pkgs = import inputs.nixpkgs-cumserver {
              system = "x86_64-linux";
              overlays = [ self.overlays.default ];
            };

            modules = [ ./home/hosts/cumserver-dev.nix ];

            extraSpecialArgs = {
              inherit self;
            };
          };

      # FIXME: This is a bit overengineered
      easy-hosts =
        let
          username = "sleroq";
          withNixpkgsFor =
            name: extra:
            let
              key = "nixpkgs-" + name;
            in
            extra
            // {
              # TODO: Refactor
              nixpkgs = if builtins.hasAttr key inputs then builtins.getAttr key inputs else inputs.nixpkgs;
            };
        in
        {
          hosts = {
            interplanetary = withNixpkgsFor "interplanetary" {
              tags = [ "linux-personal" ];

              specialArgs = {
                inherit inputs username;
                flakeRoot = "/home/sleroq/develop/other/dotfiles";
              };
              modules = [
                ./hosts/interplanetary/miku.nix
                inputs.home-manager-interplanetary.nixosModules.home-manager
                inputs.ph.nixosModules.default
                inputs.aagl.nixosModules.default
                inputs.entropy.nixosModules.default
                {
                  home-manager.sharedModules = [
                    inputs.caelestia_shell-interplanetary.homeManagerModules.default
                  ];
                }
                { home-manager.users.${username}.imports = [ ./home/hosts/interplanetary.nix ]; }
              ];
            };

            cumserver = withNixpkgsFor "cumserver" {
              arch = "x86_64";
              tags = [ "server" ];

              specialArgs = {
                inherit inputs;
                secrets = import ./hosts/cumserver/secrets/default.nix;
              };
              modules = [
                inputs.disko.nixosModules.disko
                inputs.mailserver.nixosModules.default
                inputs.starflake.nixosModules.default
                inputs.sieve.nixosModules.sieve
                inputs.nixos-facter-modules.nixosModules.facter
              ];
            };

            div = withNixpkgsFor "div" {
              arch = "x86_64";
              tags = [ "server" ];

              specialArgs = {
                inherit inputs;
              };

              modules = [
                inputs.disko.nixosModules.disko
                inputs.starflake.nixosModules.default
              ];
            };

            roundy = withNixpkgsFor "roundy" {
              arch = "x86_64";
              tags = [ "server" ];
              specialArgs = {
                inherit inputs;
                secrets = import ./hosts/roundy/secrets/default.nix;
              };
              modules = [ inputs.starflake.nixosModules.default ];
            };

            ru-relay = withNixpkgsFor "ru-relay" {
              arch = "x86_64";
              tags = [ "server" ];

              specialArgs.secrets = import ./hosts/ru-relay/secrets/default.nix;
              modules = [
                inputs.disko.nixosModules.disko
              ];
            };

            warsaw = withNixpkgsFor "warsaw" {
              arch = "x86_64";
              tags = [ "server" ];

              specialArgs.secrets = import ./hosts/warsaw/secrets/default.nix;
              modules = [ inputs.disko.nixosModules.disko ];
            };

            slekek = withNixpkgsFor "slekek" {
              arch = "x86_64";
              tags = [ "server" ];

              specialArgs = {
                inherit inputs username;
                secrets = import ./hosts/slekek/secrets/default.nix;
              };
              modules = [
                inputs.cumcraft.nixosModules.default
                inputs.disko.nixosModules.disko
                inputs.jovian.nixosModules.default
              ];
            };

            portable =
              let
                flakeRoot = "/Users/sleroq/develop/dotfiles";
              in
              withNixpkgsFor "portable" {
                tags = [ "macos" ];
                arch = "aarch64";
                class = "darwin";

                specialArgs = {
                  inherit username flakeRoot;
                };

                modules = [
                  inputs.determinate.darwinModules.default
                  inputs.agenix.darwinModules.default
                  inputs.ph.darwinModules.default
                  inputs.home-manager-portable.darwinModules.home-manager
                  (
                    { inputs, inputs', ... }:
                    {
                      home-manager = {
                        useGlobalPkgs = true;
                        useUserPackages = true;
                        backupFileExtension = "hm-bak";
                        sharedModules = [
                          inputs.agenix.homeManagerModules.default
                          ./home/modules/programs
                          ./home/modules/editors
                          ./home/modules/development.nix
                        ];
                        users.${username}.imports = [ ./home/hosts/portable.nix ];

                        extraSpecialArgs = {
                          inherit self inputs inputs';
                          opts = rec {
                            inherit username;
                            flakeRoot = "/Users/sleroq/develop/dotfiles";
                            realConfigs = "${flakeRoot}/home/config";
                          };
                        };
                      };
                    }
                  )
                ];
              };
          };

          shared.modules = [
            (
              { inputs, ... }:
              {
                nixpkgs.overlays = [ inputs.self.overlays.default ];
              }
            )
          ];

          perTag = tag: {
            modules = builtins.concatLists [
              (nixpkgs.lib.optionals (tag == "linux-personal") [
                (
                  { inputs, inputs', ... }@args:
                  (import ./home/default.nix) (
                    args
                    // rec {
                      agenixModule = inputs.agenix.homeManagerModules.default;
                      inherit inputs';
                      inherit (inputs) self;

                      # FIXME: Feels like this should really be per-host, without this confusing grouping
                      flakeRoot = "/home/sleroq/develop/other/dotfiles";
                      realConfigs = "${flakeRoot}/home/config";
                    }
                  )
                )

                ./shared
              ])
              (nixpkgs.lib.optionals (tag != "macos") [
                inputs.agenix.nixosModules.default
              ])
            ];

            specialArgs = nixpkgs.lib.optionalAttrs (tag == "linux-personal") {
              secrets = import ./shared/secrets/default.nix;
            };
          };
        };
    };
}
