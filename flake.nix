{
  description = "kwm, a DWM-like window manager for river";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # river 0.5, from its main branch. The screenshots run kwm in it.
    river = {
      url = "git+https://codeberg.org/river/river.git?ref=main";
      flake = false;
    };
    # The GTK themes of the screenshots of the title bar (dark and light).
    win-classic-theme = {
      url = "git+https://github.com/menduz/win-classic-theme.git?ref=main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      river,
      win-classic-theme,
    }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forEachSystem = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      build =
        pkgs:
        let
          # The package of the overlay.
          inherit (self.overlays.default pkgs pkgs) kwm;
          river-main = pkgs.callPackage ./nix/river.nix { src = river; };
          themes = win-classic-theme.packages.${pkgs.stdenv.hostPlatform.system};
          shots = pkgs.callPackage ./nix/screenshots.nix {
            inherit kwm;
            river = river-main;
            # The light theme is the Windows Standard scheme.
            themes = [
              themes.dark
              themes.windows-standard
            ];
          };
          tests = pkgs.callPackage ./nix/tests.nix {
            inherit kwm;
            river = river-main;
            notifyThemes = [
              themes.windows-standard
              themes.teal
            ];
            inherit (themes) se98;
          };
          # The page of the playground with the wasm of kwm and the themes.
          playground = pkgs.callPackage ./nix/playground.nix {
            inherit kwm;
            themes = [
              themes.dark
              themes.windows-standard
              themes.teal
            ];
          };
        in
        {
          inherit
            kwm
            river-main
            shots
            tests
            playground
            ;
        };
    in
    {
      # The overlay adds kwm to nixpkgs. Refer to nix/overlays.nix.
      overlays = import ./nix/overlays.nix { inherit self; };

      packages = forEachSystem (
        pkgs:
        let
          b = build pkgs;
        in
        {
          default = b.kwm;
          inherit (b) kwm playground;
          river = b.river-main;
          inherit (b.shots) screenshots screenshot;
          test-maximize = b.tests.maximize;
          test-focus = b.tests.focus;
          test-bar = b.tests.bar;
          test-title-bar = b.tests.title-bar;
          test-drag = b.tests.drag;
          test-border-resize = b.tests.border-resize;
          test-notify = b.tests.notify;
          test-offscreen = b.tests.offscreen;
          test-tray = b.tests.tray;
          test-gauge = b.tests.gauge;
          test-badge = b.tests.badge;
          test-theme = b.tests.theme;
          test-deck = b.tests.deck;
          test-csd-margin = b.tests.csd-margin;
          test-tooltip = b.tests.tooltip;
          test-flex = b.tests.flex;
          test-overlay = b.tests.overlay;
          test-sandbox-verify = b.tests.sandbox-verify;
          test-tabs = b.tests.tabs;
          test-panes = b.tests.panes;
          test-floating-panes = b.tests.floating-panes;
          test-activity = b.tests.activity;
          test-wm-restart = b.tests.wm-restart;
          test-nvml = b.tests.nvml;
        }
      );

      checks = forEachSystem (
        pkgs:
        let
          b = build pkgs;
        in
        b.tests.checks // { playground = b.playground; }
      );

      devShells = forEachSystem (
        pkgs:
        let
          b = build pkgs;
        in
        {
          default = pkgs.callPackage ./nix/shell.nix {
            inherit (b.shots) screenshot;
            update-screenshots = b.shots.update;
          };
        }
      );

      formatter = forEachSystem (pkgs: pkgs.nixfmt-rfc-style);
    };
}
