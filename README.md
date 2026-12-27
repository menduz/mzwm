<div align="center">
    <img alt="kwm" src="./logo/kwm.svg" width="256">
</div>

# kwm - kewuaa's Window Manager

[River] is a non-monolithic Wayland compositor, it does not combine the
compositor and window manager into one program.

kwm is a DWM-like dynamic tiling window manager implementing the
river-window-management-v1 protocol.

# Screenshots

![The default configuration: the bar with the tags, the layout, the title,
the widgets and the tray, and three terminals with title bars in the tile
layout](./screenshots/kwm.png)

kwm is made for [win-classic-theme], a GTK theme of the classic Windows
look. kwm reads the colors of the current GTK theme (`GTK_THEME`) for the
title bars and the raised border, thus they look like the windows of the
theme. The screenshots below use its dark scheme and its light scheme
(Windows Standard), with three terminals and a floating terminal.

| | Dark | Light |
| --- | --- | --- |
| Flat border (an outline) | ![The dark scheme with the flat border](./screenshots/title-bar-flat-dark.png) | ![The light scheme with the flat border](./screenshots/title-bar-flat-light.png) |
| Raised border, without outline | ![The dark scheme with the raised border](./screenshots/title-bar-raised-dark.png) | ![The light scheme with the raised border](./screenshots/title-bar-raised-light.png) |

`screenshots/kwm.png` shows `config.def.zon`, without a GTK theme. The
others are presets of `nix/screenshot.sh`: each one changes the border of
`config.def.zon` and sets `GTK_THEME`. The build makes them in the Nix
sandbox: river runs with the headless backend of wlroots, and the clock and
the meters have fixed values. Thus each build gives the same pixels. To make
them again after a change, run `update-screenshots` in `nix develop`.

## Features

- **Layouts:** tile, grid, deck and scroller, with per-tag states

- **Tags:** organize windows with tags instead of workspaces, with shift-tags
support

- **Rules:** regex pattern matching for window rules

- **Modes:** separate keybindings for each mode (default, lock, passthrough,
custom)

- **Window States:** swallow, maximize, fullscreen, fake fullscreen, floating,
sticky

- **Title Bars:** kwm always asks for server side decorations. A window with
  them gets a title bar with a close button, as the caption of
  [win-classic-theme], in the colors of the GTK theme of the window. A
  client without xdg-decoration draws its own decorations. The title bar
  of a floating window is above its place: a window that floats at the top
  of the usable area goes down first, so that the bar of kwm (or the edge
  of the output) does not hide its title bar, then shows it

- **Borders:** a flat border, or the raised border of Windows with the colors
  of the GTK theme. Both go around the title bar

- **Host Windows:** the windows of a sandbox (a cgroup
  `sandbox-<name>.slice` that agrees with the Wayland security context) on
  the same tags share one window, tiled or floating with all its tabs, with
  the tag of the sandbox and a tab for each of them in its title bar, as
  the tab control of Windows; only the active tab shows. The windows of
  the host (in no sandbox) share host windows of their own the same way,
  with the tag `host` on a neutral color of the theme, apart from every
  sandbox. A window that
  changes its floating state gets a host window of its own. A click selects a tab, a drag
  along the tab bar moves it, a drag out of the tab bar gives it a host
  window of its own, and a drop of a tab or of a window moved by its title
  bar on the tab bar of a host window of the same sandbox makes it a tab
  there (Mod1-Mod4-Left/Right/Up/Down from the keyboard; Mod4-]/[ select a
  tab too). A middle click on a
  tab closes its window, as the close button of the active tab. A change of the tags or
  of the output of a tab moves the host window with all its tabs, and
  the active tab stays active. A maximized host window has no title
  bar: the bar shows its tabs. A drag by the tag or by the empty part of
  the tab bar moves the host window with all its tabs, and a drop of it on
  the tab bar of a host window of the same sandbox merges them. A host
  window holds a tree of panes, as the split tree of Ghostty: a tab dropped
  near an edge of the client of a pane splits the pane, near its center it
  joins the tabs of the pane; each pane shows the active tab of its tabs
  with a row of tabs, and the band between two panes resizes them.
  Mod1-Tab and Mod1-Shift-Tab go through the panes of the host window,
  then to the next or the previous window (`focus_iter` with `panes`).
  `tabs.enabled` in the configuration; `proofs/host-tabs/`,
  `proofs/host-panes/` and `proofs/pane-cycle/` have the Rocq models of
  the rules

- **Activity:** with the global `river_window_activity_v1` of the river
  fork of mzde, kwm gets the activation requests of xdg-activation, the
  idle inhibitors and the exported handles of the windows. A click on a
  notification gives the client an activation token of kwm before
  `ActionInvoked`, and the window that the client activates with it shows,
  on its tags and as the active tab; a notification without an action
  shows its window itself. A window that holds an idle inhibitor or a lock
  of the Inhibit portal (`InhibitStart` and `InhibitEnd` of kwm, that
  kwm-portal calls) is busy: a spinner turns in place of its icon. A window
  without the focus that asks for attention, gets a notification or stops
  being busy has activity: its tab blinks, and so does its tag in the bar.
  FEATURES.md section AC; `proofs/activity/` has the Rocq model

- **Autostart:** run commands on startup

- **Status Bar:** dwm-like bar, supporting static text, stdin, and fifo, with
  customized colors

- **Notifications:** with the tray, kwm is the notification server
  (`org.freedesktop.Notifications`), with the behavior of dunst and fixed
  values in the code: refer to [doc/dunst.md](./doc/dunst.md). A
  notification of a sandbox shows a tag with the name of the sandbox, and
  the actions of a notification are buttons, as in a dialog of
  win-classic-theme; a critical notification flashes with the blinking
  widgets of the bar, in their colors, until the pointer is on it

- **Configuration:** support both compile-time and runtime configuration,
  reloading on the fly

See the default [configuration](./config.def.zon) file for detailed features.

## Dependencies

- wayland (libwayland-client)
- xkbcommon
- pixman (if bar enabled)
- fcft (if bar enabled)
- wayland-protocols (compile only)

## Build

Requires Zig 0.17.1. The Nix package and development shell pin this version.

```
zig build -Doptimize=ReleaseSafe
```

- `-Dllvm`: force using LLVM compiler and linker
- `-Dconfig`: specify the default config file path (defaults to `config.zon`,
  copied from `config.def.zon` if missing)
- `-Dbackground`: enable or disable the solid background (defaults to `false`)
- `-Dbar`: enable or disable the status bar (defaults to `true`)
- `-Dkwim`: if to call [kwim] automatically (defaults to `true`)

### Source layout

`src/` has one directory for each Zig module of `build.zig`:

- `lib/`: the logic of kwm without Wayland objects: the rules of the
  windows, the layouts and the focus, the drawing of the decorations and
  of the notifications, the colors of the themes, and the parsing of the
  files that kwm reads. The module has no imports, so a file in it cannot
  use a Wayland object, the configuration, a system call or a build
  option: the compiler refuses one. `root.zig` lists its files; a
  directory (`notify/`) has a file of the same name beside it
  (`notify.zig`) that exports its files. Every file has tests
  (`playground/test.sh` runs them in a second, without the environment of
  kwm).
- `wm/`: the window manager: the client of river (`root.zig` is the main
  loop, `context.zig` the state, `seat.zig`, `window.zig`, `output.zig`),
  the layouts, the bindings, the bar with its widgets and its tray, the
  tooltips and the overlay, the notifications on D-Bus (`notify/`), and
  the decorations that kwm draws around the windows (`decoration/`,
  `render/`). It applies the rules of `lib` and imports it as `lib`.
- `config/`: the configuration file (`config.zig`), with the types of `wm`
  and `lib`.
- `playground/`: the look of kwm in a browser, drawn by `lib`: the scene,
  the pointer and the controls of the page. It compiles to the native
  tests and to WebAssembly.
- `wasm/`: the WebAssembly of the playground: the functions that the page
  calls (`root.zig`) and the tool that writes `playground/kwm-wasm.js`
  (`embed.zig`).
- `menu-helper/`: `kwm-menu`, the one C program of kwm: the menus, as GTK 3
  menus with libdbusmenu-gtk3 (as waybar). kwm itself links no toolkit; it
  starts `kwm-menu` for each menu (`wm/tray/menu.zig`).
- `main.zig` (the executable), `flags.zig`, `posix.zig` and
  `preprocess_config.zig` (the build tool of `config.zon`).

A rule of kwm goes in `lib`, with its tests, before the Wayland files of
`wm` apply it: see "How to change kwm" in [FEATURES.md](./FEATURES.md).

## Installation

<a href="https://repology.org/project/kwm-window-manager/versions">
  <img align="right" width="192" src="https://repology.org/badge/vertical-allrepos/kwm-window-manager.svg">
</a>

See [packages.md] for community maintained packages.

```sh
zig build install -Doptimize=ReleaseSafe
```

- `--prefix`: specify the path to install files

## Configuration

### Compile Time

Make custom modifications in `config.zon` (if `-Dconfig` is not specified).

### Runtime

`kwm` searches for a user configuration in the following paths:
- `$XDG_CONFIG_HOME/kwm/config.zon`
- `$HOME/.config/kwm/config.zon`

The user configuration overrides compile-time configuration. You only need to
specify the values you want to change, rather than duplicating the entire
configuration.

User configuration can be reloaded on the fly with
<kbd>mod4</kbd>+<kbd>shift</kbd>+<kbd>r</kbd>.

## Configuration Preprocessing

Before loading the configuration, `kwm` can pre-process it by evaluating the
conditions, which allows per-host configuration.

Syntax:

```zig
// @include(file)
// @if(condition)
// @elif(condition)
// @else
// @endif
```

*Conditions* (separated by `,`):

- hostname=HOSTNAME
- env:KEY=VALUE
- env_contains:KEY

## Usage

Run `kwm` in your river init file, or start it with `river -c kwm`.

See `kwm(1)` man page for complete documentation.

See [Useful Software] in river wiki for compatible software.

### Keybindings

See [keybindings] or `KEYBINDINGS` section in `kwm(1)` man page for default
keybindings.

### Keymaps

Keyboard mapping can be customized by setting XKB layout rules before launching
river. For example, to swap <kbd>CapsLock</kbd> with <kbd>Escape</kbd>, and
<kbd>Mod1</kbd> with <kbd>Mod4</kbd>:

```sh
export XKB_DEFAULT_OPTIONS=caps:swapescape,altwin:swap_alt_win
```

See `xkeyboard-config(7)` man page for all options.

### Input Manager

There is an input device manager for river separated from `kwm` called [kwim],
implementing the river-input-management-v1 protocol and/or related protocols in
order to configure input devices independent of window manager.

When built with the `-Dkwim` option (defaults to `true`), `kwm` will call
`kwim` at startup. You can also run `kwim` to list input devices or apply a
single rule on demand.

### Present a window

river ignores xdg-activation, thus a program cannot ask for the focus of its
window. With the tray, kwm has the name `io.github.menduz.kwm` on the session
bus, and other programs can show and focus a window by its app ID:

```sh
busctl --user call io.github.menduz.kwm /io/github/menduz/kwm \
    io.github.menduz.kwm.Windows PresentAppId s foot
```

The reply is `true` when kwm has a window with this app ID (of these windows,
the window that had the focus last). When its output does not show the
window, the output shows the first tag of the window.

### Notifications

With the tray, kwm shows the notifications of the programs. The control
methods are on the same name:

```sh
busctl --user call io.github.menduz.kwm /io/github/menduz/kwm/Notifications \
    io.github.menduz.kwm.Notifications CloseTop
```

`CloseTop`, `CloseAll`, `Action u` (the action of the notification at that
position), `ShowLast`, `Show u`, `Remove u`, `ClearHistory`, `History`, and
the property `Paused`. Refer to [doc/dunst.md](./doc/dunst.md), section 12.

## Acknowledgments
Thanks to the following reference projects:

- [river] - Wayland compositor
- [river-pwm] - River-based window manager
- [machi] - River-based window manager
- [dwl] - dwm for Wayland
- [swallow patch] - swallow window patch for dwl
- [mvzr] - regex support

## License

The source code of kwm is released under the [GPL-3.0].

The protocols in `protocol/` directory prefixed with river and developed by the
[River] project are released under the ISC license (as stated in their
copyright blocks).

kwm's logo is a recreation based on [River's logo] and released under the
CC-BY-SA-4.0 license.

## Contributing

Contributions are welcome! By contributing to kwm, you agree that your
submitted code will be licensed under [GPL-3.0]. It is the contributors'
responsibility to ensure that all submitted code is either original or
GPL-3.0-compatible.

[FEATURES.md](./FEATURES.md) is the product specification: one ID for each
feature, in the order of their dependencies. A change of the behavior of
kwm follows its section "How to change kwm": the feature in FEATURES.md
first, then its Rocq claims in `proofs/`, then the playground, then the
Zig. `./features-check` checks the document and the claims that name its
features.

[GPL-3.0]: ./LICENSE
[river]: https://codeberg.org/river/river
[packages.md]: ./doc/packages.md
[Useful Software]: 	https://codeberg.org/river/wiki/src/branch/main/pages/useful-software.md
[keybindings]: ./doc/keybindings.md
[river-pwm]: https://github.com/pinpox/river-pwm
[machi]: https://codeberg.org/machi/machi
[dwl]: https://codeberg.org/dwl/dwl
[swallow patch]: https://codeberg.org/dwl/dwl-patches/src/branch/main/patches/swallow/swallow.patch
[mvzr]: https://github.com/mnemnion/mvzr
[River's logo]: https://codeberg.org/river/river/src/branch/main/logo/logo.svg
[win-classic-theme]: https://github.com/menduz/win-classic-theme
[kwim]: https://github.com/kewuaa/kwim
