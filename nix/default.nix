# Builds kwm, a window manager for river 0.4 and later. kwm is DWM-like, with
# tags and a tile layout. Upstream is https://github.com/kewuaa/kwm.
#
# `kwmSource` and `version` are for a flake that has kwm as an input, for
# example:
#
#   pkgs.callPackage "${inputs.kwm}/nix" { kwmSource = inputs.kwm; }
#
# The flake of kwm gives the package also in an overlay: nix/overlays.nix.
#
# Without them, the recipe builds the files of this repository. (callPackage
# gives the packages with the names of the arguments, and nixpkgs has a package
# "src".)
#
# Options:
#   - withBackground: kwm draws a solid background in the color of the
#     desktop. It covers the layer-shell surfaces on the bottom layer, for
#     example a wallpaper. Default: false.
#
# After a change of the Zig dependencies in build.zig.zon, the hash below
# changes. Then the build fails and shows the new hash. Put that hash below.
{
  lib,
  callPackage,
  stdenv,
  kwmZig ? callPackage ./zig.nix { },
  pkg-config,
  wayland,
  wayland-protocols,
  wayland-scanner,
  libxkbcommon,
  fcft,
  pixman,
  systemdLibs,
  libspng,
  resvg,
  libghostty-vt,
  gtk3,
  libdbusmenu-gtk3,
  gtk-layer-shell,
  glib,
  gsettings-desktop-schemas,
  wrapGAppsHook3,
  pulseaudio,
  sound-theme-freedesktop,
  kwmSource ? ../.,
  version ? "0-unstable",
  withBackground ? false,
}:
let
  zigSystemDeps = callPackage ./zig-system-deps.nix { zig = kwmZig; };

  # The files of the build. The screenshots and the Nix files are not part of
  # it, so a new screenshot does not build kwm again.
  source = builtins.path {
    name = "kwm-source";
    path = kwmSource;
    filter =
      path: type:
      !(builtins.elem (baseNameOf path) [
        ".git"
        ".zig-cache"
        "zig-out"
        "zig-pkg"
        "result"
        "nix"
        "screenshots"
        "flake.nix"
        "flake.lock"
      ]);
  };
in
stdenv.mkDerivation (finalAttrs: {
  pname = "kwm";
  inherit version;
  src = source;

  deps = zigSystemDeps {
    inherit (finalAttrs) pname src;
    # The name of the packages comes from build.zig.zon, not from the version
    # of kwm: the version has the date of the tree, so each build of another
    # tree gave the packages a new name, and Nix fetched them again (a fetch
    # that the firewall can refuse). With this name, a build reuses the
    # packages of the store until build.zig.zon changes.
    version = "zon-" + builtins.substring 0 12 (builtins.hashFile "sha256" (kwmSource + "/build.zig.zon"));
    # fcft and pixman are lazy dependencies. Only the bar uses them.
    fetchAll = true;
    hash = "sha256-8FOprauaLZ8J/a7pCUypgbBTzJu6KaH9NrM62f9ZUGM=";
  };

  strictDeps = true;

  nativeBuildInputs = [
    pkg-config
    wayland-scanner
    kwmZig
    # The wrapper of kwm-menu (GTK 3) gives it the GSettings schemas, the
    # data directories and the loaders of gdk-pixbuf (SVG icons): kwm runs
    # from a systemd unit, without the environment of a desktop session, and
    # kwm-menu gets the environment of kwm.
    wrapGAppsHook3
  ];

  # Only kwm-menu uses GTK: kwm itself has no wrapper.
  dontWrapGApps = true;
  postFixup = ''
    wrapGApp "$out/bin/kwm-menu"
  '';

  buildInputs = [
    fcft
    libxkbcommon
    pixman
    # sd-bus for the tray, and the icons of the tray.
    systemdLibs
    libspng
    resvg
    # The terminal of the overlay.
    libghostty-vt
    # The menus: kwm-menu, GTK 3 with libdbusmenu-gtk3, as waybar. Refer to
    # src/menu-helper/kwm-menu.c.
    gtk3
    libdbusmenu-gtk3
    gtk-layer-shell
    glib
    gsettings-desktop-schemas
    wayland
    # build.zig asks pkg-config for the protocol directory of wayland-scanner.
    wayland-scanner
    wayland-protocols
  ];

  zigBuildFlags = [
    "--system"
    "${finalAttrs.deps}"
    # The release compiler's native-target detection does not find the Nix
    # interpreter in the sandbox. Set it for binaries and tests explicitly.
    "-Ddynamic-linker=${stdenv.cc.bintools.dynamicLinker}"
    "-Dversion-string=${finalAttrs.version}"
    # A solid background covers the layer-shell surfaces on the bottom layer,
    # for example a wallpaper.
    "-Dbackground=${lib.boolToString withBackground}"
    # kwm starts kwim to apply the input rules of the kwm configuration.
    "-Dkwim=true"
    # The tray in the bar (StatusNotifierItem).
    "-Dtray=true"
    # The overlay of the Super key.
    "-Doverlay=true"
    # The sound of a new notification (src/wm/notify.zig): message.oga of
    # sound-theme-freedesktop, with paplay.
    "-Dnotify-sound-player=${lib.getExe' pulseaudio "paplay"}"
    "-Dnotify-sound-file=${sound-theme-freedesktop}/share/sounds/freedesktop/stereo/message.oga"
  ];

  # `zig build test`, with the dependencies of the build. Without --system,
  # zig tries to download them.
  doCheck = true;
  zigCheckFlags = finalAttrs.zigBuildFlags;

  meta = {
    description = "DWM-like dynamic tiling window manager for river";
    homepage = "https://github.com/kewuaa/kwm";
    license = lib.licenses.gpl3Only;
    mainProgram = "kwm";
    platforms = lib.platforms.linux;
  };
})
