# The tests of kwm. They run kwm in river with the headless backend of
# wlroots.
#
# `kwm-test-<name>` runs test-<name>.sh, and `checks.<name>` runs it in the
# sandbox (`nix flake check`). test-lib.sh holds the shared part.
{
  lib,
  runCommand,
  runCommandCC,
  writeShellApplication,
  makeFontsConf,
  kwm,
  river,
  dbus,
  python3,
  coreutils,
  findutils,
  gnugrep,
  wtype,
  wlrctl,
  wlr-randr,
  grim,
  procps,
  wayland-scanner,
  pkg-config,
  wlr-protocols,
  wayland-protocols,
  wlroots,
  terminus_font,
  dejavu_fonts,
  # The schemes of win-classic-theme for the notifications, and the icon
  # theme SE98 of win-classic-theme.
  notifyThemes,
  se98,
}:
let
  python = python3.withPackages (ps: [
    ps.pywayland
    ps.pillow
    ps.dbus-next
  ]);

  # The pywayland modules of the virtual input protocols, for test-input.py,
  # of wlr-layer-shell, for test-layer.py, and of security-context-v1, for
  # test-security-context.py. wayland.xml is necessary for
  # the types of the core protocol, xdg-shell.xml for wlr-layer-shell.
  # pywayland-scanner finds the directory of wayland.xml with pkg-config.
  protocols =
    runCommand "kwm-test-protocols"
      {
        nativeBuildInputs = [
          python
          pkg-config
          wayland-scanner
        ];
      }
      ''
        mkdir -p $out/kwm_test_protocols
        touch $out/kwm_test_protocols/__init__.py
        pywayland-scanner -o $out/kwm_test_protocols -i \
          ${wayland-scanner}/share/wayland/wayland.xml \
          ${wlr-protocols}/share/wlr-protocols/unstable/wlr-virtual-pointer-unstable-v1.xml \
          ${wlr-protocols}/share/wlr-protocols/unstable/wlr-layer-shell-unstable-v1.xml \
          ${wayland-protocols}/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml \
          ${wayland-protocols}/share/wayland-protocols/staging/security-context/security-context-v1.xml \
          ${wayland-protocols}/share/wayland-protocols/staging/ext-session-lock/ext-session-lock-v1.xml \
          ${wlroots.src}/protocol/virtual-keyboard-unstable-v1.xml
      '';

  # The exit handler of test-spawn.sh in kwm (LD_PRELOAD).
  spawnPreload = runCommandCC "kwm-test-spawn-preload" { } ''
    mkdir -p $out/lib
    $CC -shared -fPIC -O2 -Wall -Wextra -o $out/lib/kwm-test-spawn-preload.so \
      ${./test-spawn-preload.c}
  '';

  # A fake libnvidia-ml.so.1 for test-nvml.sh: one GPU, a mode file and the
  # counts of the calls (fake-nvml.c).
  fakeNvml = runCommandCC "kwm-test-fake-nvml" { } ''
    mkdir -p $out/lib
    $CC -shared -fPIC -O2 -Wall -Wextra -Wl,-soname,libnvidia-ml.so.1 \
      -o $out/lib/libnvidia-ml.so.1 ${./fake-nvml.c}
  '';

  # kwm with the solid background, for the tests of the desktop color. The
  # package of the flake has no background. The tests of the package ran
  # already.
  kwmWithBackground = kwm.overrideAttrs (old: {
    zigBuildFlags = map (
      flag: if flag == "-Dbackground=false" then "-Dbackground=true" else flag
    ) old.zigBuildFlags;
    doCheck = false;
  });

  # The command kwm-test-<name> runs test-<name>.sh in the environment of the
  # tests, with the kwm package `kwmPackage`.
  mkTestWith =
    kwmPackage: name:
    writeShellApplication {
      name = "kwm-test-${name}";
      runtimeInputs = [
        kwmPackage
        river
        dbus
        python
        coreutils
        findutils
        gnugrep
        wtype
        wlrctl
        wlr-randr
        grim
        procps
      ];
      text = ''
        # The fonts of the bar in config.def.zon.
        export FONTCONFIG_FILE=${
          makeFontsConf {
            fontDirectories = [
              terminus_font
              dejavu_fonts
            ];
          }
        }
        export DBUS_SESSION_CONF=${dbus}/share/dbus-1/session.conf
        export TEST_CLIENT=${./test-client.py}
        export TEST_LIB=${./test-lib.sh}
        export TEST_INPUT=${./test-input.py}
        export TEST_LAYER=${./test-layer.py}
        export TEST_PORTAL=${./test-portal.py}
        export TEST_CAPTIONS=${./test-captions.py}
        export TEST_TRAY=${./test-tray.py}
        export TEST_SECURITY_CONTEXT=${./test-security-context.py}
        export TEST_NOTIFY=${./test-notify.py}
        export TEST_LOCK=${./test-lock.py}
        export TEST_SPAWN_PRELOAD=${spawnPreload}/lib/kwm-test-spawn-preload.so
        export TEST_FAKE_NVML=${fakeNvml}/lib
        export TEST_DEFAULT_CONFIG=${../config.def.zon}
        export TEST_NOTIFY_THEMES=${lib.makeSearchPath "share" notifyThemes}
        export TEST_ICON=${se98}/share/icons/SE98/devices/32/drive-harddisk.png
        export PYTHONPATH=${protocols}
        exec bash ${./. + "/test-${name}.sh"} "$@"
      '';
    };

  mkTest = mkTestWith kwm;

  # A check runs the test in the sandbox (`nix flake check`).
  mkCheck =
    name: description:
    runCommand "kwm-test-${name}"
      {
        nativeBuildInputs = [ tests.${name} ];
        meta.description = description;
      }
      ''
        kwm-test-${name}
        touch "$out"
      '';

  tests = {
    maximize = mkTest "maximize";
    focus = mkTest "focus";
    bar = mkTest "bar";
    title-bar = mkTest "title-bar";
    drag = mkTest "drag";
    border-resize = mkTest "border-resize";
    offscreen = mkTest "offscreen";
    tray = mkTest "tray";
    gauge = mkTest "gauge";
    badge = mkTest "badge";
    # The test of the theme also looks at the desktop color.
    theme = mkTestWith kwmWithBackground "theme";
    deck = mkTest "deck";
    csd-margin = mkTest "csd-margin";
    tooltip = mkTest "tooltip";
    flex = mkTest "flex";
    overlay = mkTest "overlay";
    sandbox-verify = mkTest "sandbox-verify";
    notify = mkTest "notify";
    pinned = mkTest "pinned";
    tabs = mkTest "tabs";
    panes = mkTest "panes";
    floating-panes = mkTest "floating-panes";
    activity = mkTest "activity";
    wm-restart = mkTest "wm-restart";
    spawn = mkTest "spawn";
    nvml = mkTest "nvml";
  };
in
tests
// {

  checks = {
    maximize = mkCheck "maximize" "The maximized state of the windows of kwm";
    focus = mkCheck "focus" "The keyboard focus of the windows of kwm";
    bar = mkCheck "bar" "A change of the status of the bar needs no manage sequence";
    title-bar = mkCheck "title-bar" "The title bar of a window with server side decorations";
    gauge = mkCheck "gauge" "The gauge widget draws two bars with one border between them, and a column for each core";
    badge = mkCheck "badge" "A flashing badge changes between white text on a red fill and the text of the bar, at the same place";
    tray = mkCheck "tray" "The collapsed tray shows the symbolic items, the items that need attention, and all items under the pointer";
    drag = mkCheck "drag" "A drag of a window by its title bar makes it floating, and an edge of the output makes it tiled";
    border-resize = mkCheck "border-resize" "A drag of the border resizes a floating window, and the column of a tiled window";
    offscreen = mkCheck "offscreen" "Floating windows can move and resize partly offscreen without losing their geometry";
    theme = mkCheck "theme" "kwm follows the GTK theme of the settings portal, also for the desktop color";
    deck = mkCheck "deck" "The stack of the deck layout is an accordion";
    csd-margin = mkCheck "csd-margin" "The margin of a window with client side decorations";
    tooltip = mkCheck "tooltip" "The pointer goes straight down into a tooltip with click commands";
    flex = mkCheck "flex" "Super+= tiles one or two windows and arranges larger workspaces in floating columns";
    overlay = mkCheck "overlay" "Super down shows the band of the key bindings, and other modifiers filter it";
    sandbox-verify = mkCheck "sandbox-verify" "A window whose cgroup and Wayland security context do not agree shows a red warning";
    notify = mkCheck "notify" "The notification server: the look, the pointer, the pause, the history and the control methods";
    pinned = mkCheck "pinned" "The window rules with sticky: the prompts of OpenSnitch and pinentry float and show on all tags";
    tabs = mkCheck "tabs" "The host windows: the windows of a sandbox share one window with tabs; the keyboard, the pointer and the bar";
    panes = mkCheck "panes" "The panes of a host window: a drop at an edge of a pane splits it, the band resizes the sides, the pointer on a pane without the focus focuses it, a drop at the center joins the tabs, a pane goes with its last tab, Alt+Tab goes through the panes then the windows, Super+] and Super+[ go around the tabs of a pane, and Super+Tab goes to the next tag with a window";
    floating-panes = mkCheck "floating-panes" "A floating host window with panes keeps its size and its place through the hovers and the focus changes, and its title bar spans it";
    wm-restart = mkCheck "wm-restart" "The restart key of the river fork: Super+Ctrl+Alt+F12 runs RIVER_WM_RESTART_COMMAND, also while kwm hangs";
    activity = mkCheck "activity" "The activity of the windows: busy with an idle inhibitor or a lock of the Inhibit portal, activity without the focus, attention for a foreign activation token, and the token of a notification that presents the window";
    spawn = mkCheck "spawn" "A process that kwm starts leaves no copy of kwm: the copies exit without the exit handlers of kwm";
    nvml = mkCheck "nvml" "The NVIDIA GPUs of the temperature widget: NVML only for a reading and only while a GPU is awake, each cause logged one time, the GPUs again after a reading that succeeds";
  };
}
