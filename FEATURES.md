# The features of kwm

This document is the product specification of kwm: each feature that a
user can see, in short statements. It is the list for the translation of
kwm to Rust and for the formal verification of each feature. README.md
gives the overview and config.def.zon the values; this document gives the
rules.

How to read it:

- Each feature has an ID, for example HW3. The IDs of a section go up;
  a removed ID is never used again. A feature uses only the features
  before it: a reference, for example (refer to TG2), always points back,
  and `./features-check` verifies it. The last section gives the graph of
  the sections.
- A sentence tells one rule. The present tense tells what kwm does. A
  value in the text is the default of config.def.zon, unless the text
  says that it is a constant.
- "The window" is the focused window when the text names no other one.
- A later feature can refine an earlier one; the later one says so (HW5
  refines FO9).
- A feature that is not in the Zig yet starts with the steps done, in
  brackets: `[spec]` (only this document), `[verified]` (its claims
  hold), `[playground]` (the playground shows it), or a list of them. The
  marker goes when the Zig lands; `./features-check` accepts only these
  words.

## How to change kwm

This document comes first. The rules below are not optional: a change of
the behavior of kwm that does not follow them is not complete, and a
review must refuse it. The order of work for a new feature, or for a
change of a feature, is:

1. **The feature first.** Write the feature in this document before any
   other file changes: a new ID at the end of its section, or a new text
   for the features that change, with backlinks only, and the marker
   `[spec]`. Each rule is one sentence that a theorem or a test can
   check. Run `./features-check`.
2. **Verify it.** Give the feature a Rocq model before the code exists:
   a new `proofs/<name>/` (the skill `rocq-verify` makes one), or new
   claims in the model of its section (`proofs/host-tabs/` for HW,
   `proofs/host-panes/` for the panes of HW, `proofs/dunst-queue/` for
   NT). The `says` of each claim ends with the
   IDs of the features that it proves, for example `(HW5)`; `./gate
   check` must be green and `./gate mutants` must reject each mutant;
   the marker becomes `[verified]`. A feature that is only drawing or
   protocol (no decision) gets a Zig test and a headless test in place
   of a claim: its text says which.
3. **Validate in the playground.** Make the look and the pointer work in
   the playground before the Wayland files: the drawing in a file of
   `src/lib/` (the module without Wayland objects; the playground compiles
   it to WebAssembly: `zig build playground`), the scene and the pointer in
   `src/playground/`, a URL state (`#hover`, `#drag`, `#preset`) for each
   new state, and a screenshot against the reference image; the marker
   adds `playground`. A feature without a look (a queue, a rule of the
   tags) skips this step, and its text says so.
4. **Then Zig.** Put the rule in a file of `src/lib/` (a file without
   Wayland objects: the compiler refuses one there), with tests (`nix
   build path:.`), then apply it in the Wayland files of `src/wm/`; add
   the headless test `nix/test-<name>.sh` and its check in
   `nix/tests.nix`. The playground has no copy of a function of kwm: it draws
   with the same files. Run `./gate check` again: the anchors of the
   proofs move with the code (`./gate drift`, then `record --because`).
   The marker goes.
5. **One change.** The text of the feature, its claims, the playground
   and the Zig go in one commit, or in a series that ends green, with the
   IDs in the commit message. A behavior that goes away leaves this
   document and its claims in the same commit. No Zig for a behavior
   that this document does not have.

Before each commit of kwm: `./features-check`, `./gate check` in each
`proofs/*`, `nix build path:.`, and the headless checks of the sections
that changed.

## 1. Foundations (FD)

**FD1. The window manager of river.** River is the compositor: it draws the
windows and gets the input. kwm is a client of the protocol
river-window-management-v1 and decides the place, the size, the tags and
the focus of each window.

**FD2. The manage and render sequences.** River asks kwm for a manage
sequence before each render sequence. Each change of state (an action, a
new window, a close) applies in the next manage sequence; kwm never
changes a shell surface outside a manage or render sequence.

**FD3. A restart without river.** kwm starts and stops without the session:
the windows stay, and a new kwm takes them. kwm reads its configuration at
start, and again at a reload.

**FD4. The input manager.** With the build option `-Dkwim`, kwm starts
`kwim` 100 ms after a new input device appears. kwim configures the
devices; kwm does not.

**FD5. The session bus.** With the tray, kwm has one connection to the
session bus and the name `io.github.menduz.kwm`. The settings portal, the
present method and the notification server use this connection: without
the tray, they do not exist. kwm has no toolkit: the menus are a program of
their own, `kwm-menu`, with its own connections to the session bus and to
river.

**FD6. The command line.** `kwm -c PATH` gives the configuration file,
`-log-level` the log level, `-v` the version. `kwm bindings [MODIFIERS]`
prints the key bindings and exits; the bindings section gives the
format.

## 2. Configuration (CF)

**CF1. Two configurations.** The compile-time configuration is
`config.zon` (a copy of `config.def.zon` when it is missing). The runtime
configuration is `-c PATH`, else `$XDG_CONFIG_HOME/kwm/config.zon`, else
`~/.config/kwm/config.zon`; it gives only the fields that change. kwm
ignores an unknown field, and uses the compiled configuration when the
file does not load.

**CF2. The preprocessor.** Before the parse, `// @if(hostname=REGEX,
env:KEY=VALUE, env_contains:KEY)`, `// @elif`, `// @else`, `// @endif`
select lines, and `// @include(FILE)` inserts a file next to the
configuration. The conditions of one `@if` are all required; blocks do not
nest; an included file is not preprocessed.

**CF3. The reload.** The action `reload_config` reads the file again; on a
parse error the old configuration stays. A changed field applies by field:
`bindings` makes all bindings again, `window_rules` applies the rules to
all windows, `output_rules` to all outputs, `env`, `xcursor_theme`,
`background` and `bar` apply at once; `startup_cmds` do not run again, and
`layout` and `default_layout` apply only to new outputs.

**CF4. Colors.** A color is an integer `0xRRGGBBAA`, or the string
`"#RRGGBB"` (alpha ff) or `"#RRGGBBAA"`.

**CF5. The processes of kwm.** A process that kwm starts gets the
environment of kwm, the pairs of `env`, and `XCURSOR_THEME` and
`XCURSOR_SIZE` of `xcursor_theme`; its working directory is
`working_directory` (home, none, or a path). `startup_cmds` start with kwm
and stop when kwm exits.

**CF6. Quit.** The action `quit` exits kwm, or the river session with
`exit_session`. With `hook`, kwm runs the command first and quits only
when it exits with status 0. SIGINT, SIGTERM and SIGQUIT quit kwm.

**CF7. No copy of kwm stays.** A process that kwm starts (`CF5`) leaves
no copy of kwm: the copy that kwm forks for it ends when the program
starts, or when it cannot start, and the exit handlers of kwm and of its
libraries do not run in that copy. Thus a copy cannot keep the connection
of kwm to river, and a new kwm can manage the windows after a restart.
This is only the behavior of processes, without a decision: a Zig test
(`src/wm/forked.zig`) and the headless test `nix/test-spawn.sh` check it
in place of a claim.

## 3. Bindings and modes (BD)

**BD1. Key bindings.** A key binding has a keysym (not case sensitive),
the modifiers (shift, ctrl, mod1, mod3, mod4, mod5), an optional xkb layout
index, an optional `description`, a mode (default: "default") and an
event.

**BD2. Click and repeat events.** A `click` event runs its `pressed` and
`released` actions one time each. A `repeat` event runs its action at the
press, then after `repeat_info.delay` ms at `repeat_info.rate` per second
until the release or another key; one binding repeats at a time, with the
values of kwm, not of the device.

**BD3. Pointer bindings.** A pointer binding has a button (left, right,
middle), modifiers, a mode, and `pressed` and `released` actions. The
actions `pointer_move` and `pointer_resize` act on the window below the
pointer: they focus it, make it floating and start the move or the resize.

**BD4. Modes.** kwm has one current mode, a name of at most 16 bytes. The
bindings of the current mode are the only active bindings; "default" is
the start mode, and any other name makes a custom mode (the shipped
configuration has "passthrough": Super+F11 sends all other keys to the
window).

**BD5. The lock mode.** When the session locks, kwm saves the mode and
changes to "lock"; the unlock restores the saved mode. Only the bindings
with `mode = "lock"` work on the lock screen (the media keys in the
shipped configuration).

**BD6. Temporary modes.** `switch_mode` with `auto_quit` enters a mode
that returns to the mode before it: `once_pressed` after the next key
(an unbound key does not reach the window), `once_bound_pressed` after the
first bound key (unbound keys reach the window), `once_unbound_pressed`
at the first unbound key (bound keys run and stay in the mode).

**BD7. Actions.** An action runs in the next manage sequence (refer to
`FD2`). `group` runs a list of actions in order in that sequence. `spawn`
starts a program (a double fork, its own session, the PATH of kwm), and
`spawn_shell` runs a command with `sh -c`; both use `CF5`.

**BD8. The list of the bindings.** `kwm bindings` prints the key bindings
of the default mode: the chord (`Super+Shift+Return`, the modifiers in the
order Super, Ctrl, Alt, Shift) and the `description`, or a text made from
the action. The chords are in order without case; the digit bindings with
one description are grouped (`Super+1..9`); the list fills columns from
top to bottom, as `ls`; a filter (`Super+Shift`) keeps only the bindings
with all these modifiers.

## 4. Outputs and tags (TG)

**TG1. Outputs and the current output.** Each output has its own tags,
layout state and bar. One output is current: `focus_output_iter` goes to
the next or the previous output around the end, a click on the bar or the
background of an output makes it current, and the focus of a window makes
its output current.

**TG2. Tags.** A tag mask has 32 bits; the bar names the first 9. An
output has its shown tags; a window has its tags. A window shows on its
output when one of its tags is a shown tag of the output.

**TG3. The tags of a new window.** A new window gets the shown tags of
the current output.

**TG4. Set the output tags.** `set_output_tag` takes a mask, a direction
(the next or the previous tag), `occupied` (the next tag with a window)
or `unoccupied` (the next tag without one). A mask of 0, or the same mask,
changes nothing; a change saves the old mask as the previous tags.
Super+Tab and Super+Shift+Tab go to the next and the previous tag with a
window (`occupied`).

**TG5. Toggle tags.** `toggle_output_tag` and `toggle_window_tag` add or
remove the tags of a mask; a result of 0 is refused.

**TG6. Set the window tags.** `set_window_tag` takes the kinds of `TG4`
for the window, with the occupancy of its output. With `focus_follow`, the
output shows the new tag too.

**TG7. Shifts.** A shift moves each selected tag to the next candidate
tag, around the end of the named tags, and two tags never land on the same
tag. An occupied tag is a tag of a window of the output; without named
tags, a shift rotates the full mask by one bit.

**TG8. The main tag.** Each output has a main tag, one of its shown tags.
`TG4` keeps the main tag when it stays shown, else takes the lowest shown
tag; `TG5` changes it only when exactly one tag stays.

**TG9. The previous tags.** `switch_to_previous_tag` restores the previous
tags and main tag, and saves the current ones: two presses go and come
back.

**TG10. Sticky windows.** A sticky window shows on all tags of its output
(`toggle_sticky`, or a rule). The render does not move a focused sticky
window to the head of the focus stack.

**TG11. One tagset.** With `single_tagset`, each manage sequence gives
each tag to one output: an output that shows a tag of the current output
changes to the previous tags of the current output, each window goes to
the output that shows one of its tags, and a sticky window goes to the
current output.

**TG12. Send to an output.** `send_to_output` moves the window to the next
or the previous output and gives it the shown tags of that output, so it
stays in view.

**TG13. An output goes.** When an output goes, kwm saves its layout state
by name; its windows go to the current output, keep their tags and
remember the name of the output. When an output with that name comes back,
its state returns and these windows go back to it. A new output takes the
windows without an output and becomes current when none is.

## 5. Focus (FO)

**FO1. The focus stack.** kwm keeps the windows in the order of their last
focus. The focused window is the first window of this stack that shows on
the current output; the focus of a window puts it first and makes its
output current.

**FO2. Focus the next window.** `focus_iter` goes to the next or the
previous window that shows on the output, in the order of the layout (not
of the focus), around the end; `skip = floating` or `nonfloating` leaves
those out. In the scroller layout, `disable_wrap_around_for_scroller`
stops at the ends.

**FO3. Swap.** `swap` exchanges the tiled window with the next or the
previous tiled window that shows, around the end; the focus stays on the
moved window. A floating window does not swap.

**FO4. Zoom.** `zoom` with `swap = false` makes the tiled window the first
window of the layout (the master). With `swap = true`, it exchanges the
window with the master; when the window is the master, it exchanges it
with the tiled window focused before, which gets the focus. In the
scroller layout, zoom centers the window.

**FO5. Master and return.** `focus_master_return` focuses the master;
from the master, it returns to the tiled window focused before.

**FO6. Sloppy focus.** With `sloppy_focus`, a window gets the focus when
the pointer moves into it (a window that appears below a still pointer
does not). When no tiled window shows on the output (all windows float,
as on a desktop), only a click focuses a window. The pointer raises a
tiled window; a click focuses and raises any window.

**FO7. Cursor warp.** `cursor_warp = on_output_changed` moves the pointer
to the center of the output when the focused window is on another output;
`on_focus_changed` moves it to the center of the new focused window,
unless the pointer is already in it. A focus change made by the pointer
does not warp.

**FO8. Exclusive layer surfaces.** While a layer surface holds the
keyboard (a lock screen, a launcher), kwm does not change the focus and no
window shows as focused.

**FO9. The focus after a close.** When the focused window closes, the next
window of the stack that shows on the current output gets the focus.

**FO10. The focus of a new window.** A new window gets the focus at once.
A window without a size yet is hidden and gets the keyboard at its first
`dimensions` event, when kwm has placed it.

**FO11. The focus after a drag and drop.** River loses the keyboard focus
after a drag and drop between two clients. When a window closes that did
not have the last focus request of kwm, kwm clears the focus in this
manage sequence and requests it again in the next one.

## 6. Window states (WS)

**WS1. Floating.** A floating window keeps its own place and size and is
above all tiled windows. `toggle_floating` centers a window that becomes
floating; with `remember_floating_geometry`, the window takes the place
and size it had before it was tiled (a move to another output forgets
them).

**WS2. Auto float.** A client with a fixed size (the minimum size hint is
the maximum) or a maximum size below 600 × 400 gets a floating window,
hidden until its next size event, then centered.

**WS3. Move, resize and snap.** `move` and `resize` change a floating
window by a step; `snap` puts it at an edge of the output (the border and
the title bar included). These actions, `pointer_move` and
`pointer_resize` make a tiled window floating first. A move keeps at least
one pixel of the window on the output, and a window never covers the bar.

**WS4. Child windows.** A child window (a dialog) goes to the output of
its parent, gets the tags of the parent (the shown tags when the parent is
sticky), floats and gets the focus. The window rules apply after this.

**WS5. Fullscreen.** A fullscreen window fills its output; the output is
not arranged, the window has no border and always has the focus. A client
can ask for fullscreen and its end; `send_to_output` carries the state,
and the end of the output ends it.

**WS6. Fake fullscreen.** `toggle_fullscreen` with `in_window` tells the
client that it is fullscreen, and the window keeps its place in the
layout.

**WS7. The fullscreen toggle.** When the output has a fullscreen window,
`toggle_fullscreen` ends it and focuses that window, whichever window has
the focus. Else: a normal window becomes fullscreen (fake with
`in_window`), a fake one with `in_window` becomes normal, a fake one
without it becomes fullscreen, a fullscreen one becomes normal.

**WS8. Maximize.** A maximized window fills the usable area of the output
less one border width and ignores the layout; a floating window becomes
tiled. The state ends when the focus goes to another window or with
`toggle_floating`.

**WS9. The maximize of a client.** A client can ask for maximize only
when its window is alone: the one tiled window, or the one window when it
floats; a lone floating window becomes tiled instead. A tiled window that
fills the output is told that it is maximized.

**WS10. Swallow.** A new window swallows a terminal when it has no
`disable_swallow`, a parent process of it has a window with `is_terminal`,
and that terminal shows and is not swallowed. The new window takes the
tags, the place in the list, the focus place and (with the same floating
state) the size of the terminal; the terminal hides and leaves fullscreen,
and does not count for the occupied tags of `TG7`.

**WS11. The end of a swallow.** `toggle_swallow`, or the close of the
window, puts the terminal back after it, with its output and tags.
`toggle_swallow` on a window that swallowed nothing tries the search of
`WS10` again. `auto_swallow` tries at each new window; `toggle_auto_swallow`
changes it until the next start.

**WS12. Sizes.** A window never goes below the minimum size of the client.
A resize by the user (`WS3`, the border, the pointer) does not make a
window smaller than `resize.min_width` × `resize.min_height` (200 × 100);
a window that is smaller at the start keeps its size. A keyboard resize
keeps the center; `pointer_resize` moves the bottom right corner.

**WS13. The decoration mode.** kwm asks each window for server side
decorations (`default_window_decoration = .ssd`): kwm draws the title bar
and the border. A client without the xdg-decoration protocol draws its own
decorations (client side), and a window rule can set the mode. kwm sends
the mode again when the client changes its wish.

**WS14. Close.** `close` asks the client to close the window; the client
closes it.

**WS15. Floating above maximized.** A maximized window (`WS8`) is a tiled
window for the stacking of `WS1`: every floating window is above it, also
while the maximized window has the focus. This refines `WS8`.

## 7. Layouts (LY)

**LY1. The state of a tag.** Each output has a layout state for each of
its 32 tags, selected by the main tag (`TG8`): the layout, the previous
layout, and all the parameters of all layouts. The state starts from
`layout` and `default_layout`, and `TG13` saves and restores it by output
name.

**LY2. Tile.** `nmaster` windows in the master area take `mfact` of the
width; the other windows are the stack. `master_location` puts the master
area at the left, right, top or bottom; `inner_gap` is between windows,
`outer_gap` at the edges. The windows of a column divide its height; the
first one gets the rest of the division.

**LY3. Grid.** The windows go into a grid of ceil(sqrt(n)) columns; the
last row is centered. `direction = vertical` exchanges the axes.

**LY5. Deck.** The master area is as in tile. The stack is an accordion:
the stack window focused last is open, and the others collapse to their
title bar and border, in the order of the stack. All stack windows have
the size of the open window, so a change of the open window moves windows
and does not resize them; the pointer does not focus a collapsed window.

**LY6. Scroller.** The tiled window focused last has `mfact` of the width
of the output, its own value; the other windows line up at its left and
right in the order of the list, each with its own width, and the row
scrolls only when the focused window is out of view. `modify_mfact`
changes the width of the focused window; a new window takes the value of
the tag, or the `scroller_mfact` of its rule.

**LY9. Smart gaps.** With `smart_gaps`, one tiled window alone has no outer
gap in tile, grid and deck. A tiled window that fills the usable area of
the output has no border inset.

**LY10. Attach modes.** A new window goes into the list of windows by the
`default_attach_mode` of the layout of the current output: `top` (the
first), `bottom` (the last), `stack_top` (after the master windows, in tile
and deck), `above_focused` or `below_focused` (next to the focused window).
The defaults are `stack_top` for deck, `below_focused` for scroller and
`top` for tile and grid.

**LY11. The tuning actions.** `modify_nmaster` (at least 1; in tile and
deck), `modify_mfact` (a step or a value, in 0..1), `modify_gap` (the
inner gap, at least two border widths), `modify_master_location` (tile and
deck) and `toggle_grid_direction` change the state of the tag. When a
master window closes and the master area has more than one window, the
master area gets one window less.

**LY12. Switch layouts.** `switch_layout` sets the layout of the tag and
remembers the old one; `switch_to_previous_layout` exchanges the two.

**LY13. Flex.** `flex` counts the windows that show on the output,
floating ones included. With one or two windows: the tag gets the tile
layout with one master of half the width, and all windows are tiled; one
window with an outer gap is maximized. With three or more: the tag keeps
its layout, every window floats, and the windows go into two columns of
equal width (the left one gets the odd window), each column divided evenly
with the gaps of tile; the windows then move freely, and a new press
arranges them again. A host window is one window of the arrangement and
floats or is tiled with all its tabs. All windows leave fullscreen.

**LY14. Output rules.** An output rule matches the name of the output
(the first match wins) and gives `presentation_mode` (vsync or async), a
partial `layout` for all tags, and a `default_layout` that resets the
layout of each tag. The rules apply at each `done` event of the output.

## 8. Window rules (RL)

**RL1. The match.** A rule matches `app_id` and `title` with a pattern:
an exact string, or a regular expression with `regex`; `match_null`
matches a missing value, and an invalid expression never matches. All the
given patterns must match; the first rule that matches applies, at the
start of the window and at a reload (`CF3`).

**RL2. The fields.** A rule gives `tag`, `output` (a pattern of the output
name), `floating`, `sticky` (`TG10`), `dimension` (the first size, above the
minimum of the client), `decoration` (`WS13`), `is_terminal` and
`disable_swallow` (`WS10`), `scroller_mfact` (`LY6`) and `attach_mode`
(`LY10`, with the focus).

**RL3. The prompts.** The shipped rules make the prompts that wait for the
user (the OpenSnitch question, the pinentry of GNOME) floating and sticky,
so a change of the tags does not hide them.

## 9. Theme (TH)

**TH1. The GTK theme.** kwm takes the name of the GTK theme from
`GTK_THEME` at start (without a `:variant`); without it, from the key
`org.gnome.desktop.interface gtk-theme` of the settings portal. kwm
follows each change of that key (the portal sends `SettingChanged`) over
the connection of `FD5`.

**TH2. The colors of the theme.** The colors come from
`<theme>/xfwm4/themerc`, in `$XDG_DATA_HOME/themes`, `~/.themes` and
`$XDG_DATA_DIRS/*/themes`. A line is `key=value`; only `#rgb` and
`#rrggbb` values count. win-classic-theme writes the caption colors
(`active_color_1`, `active_gradient_color`, `active_text_color`, the
`inactive_*` ones), the window colors (`active_color_2`,
`active_hilight_2`, `active_shadow_2`, `active_border_color`),
`buttons_color`, the bar colors and `desktop_color`.

**TH3. The icon theme.** kwm follows the key `icon-theme` for the icons
of the programs. The icon of a program is the `Icon` of its desktop entry
(`<app_id>.desktop`, the lower case name, or the entry with that
`StartupWMClass`), in the icon theme, then hicolor and the pixmaps
directories; without an entry, the app ID is the icon name. A symbolic
icon (`name-symbolic`) is drawn in the text color; a name that is not
found loses its last `-part` and the search continues.

**TH4. The color scheme.** kwm follows `org.freedesktop.appearance
color-scheme` of the portal: the host prefers dark or light.

**TH5. The desktop color.** With `background`, kwm fills each output with
one color below all windows; `background_gtk_color` names a key of `TH2`
that replaces it and follows the theme. `null` leaves the desktop to
another program.

**TH6. A theme change.** A change of the theme or of the color scheme
draws the borders, the title bars, the bar (with its theme colors) and
the notifications again, without a reload.

## 10. Sandboxes (SB)

**SB1. The sandbox of a window.** kwm reads `/proc/<pid>/cgroup` of the
client (the `unreliable_pid` of river) and takes the name from the slice
`sandbox-<name>.slice` (a-z, 0-9 and `_`). When `/etc/sandboxes/config.json`
exists, a process in no sandbox slice is on the host, with the name
"host"; without the file, the window has no sandbox. kwm never reads the
environment of the process.

**SB2. The verification.** River gives kwm the Wayland security context of
the client. A process in the sandbox `<name>` must have the context with
the engine of the sandbox launcher and the app ID `<name>`; a process on
the host, or one whose cgroup kwm cannot read, must have no context. A
river without the protocol gives no contexts: all sandbox windows get the
warning.

**SB3. The warning.** When the two sources disagree, the window shows a
red `!!! <cgroup> ≠ <context>` in place of the name, never dimmed, and
the name tells what each source gave.

**SB4. The colors of the sandboxes.** The configuration file (up to 188
KB; a larger file is ignored) gives the color of each sandbox as
`#rrggbb`; a missing or invalid color is `#c01c28`. An unfocused window
has the color at half brightness; a text on the color is black or white,
the one with more contrast.

**SB5. The theme of a sandbox.** The file gives the GTK theme of a sandbox
and its dark theme. The windows of the sandbox use its dark theme when the
host prefers dark (`TH4`), else its light theme; a window of the host uses
the theme of `TH1`.

## 11. Decorations (DC)

**DC1. Which windows have a title bar.** A window with server side
decorations (`WS13`) and `title_bar = true` has a title bar, unless it is
maximized, fullscreen or tiled to fill the usable area of the output. A
tiled window holds the title bar inside its place; a floating window has
it above its geometry.

**DC2. The title bar.** The title bar is 19 px: the caption of
win-classic-theme with the icon of the program (`TH3`, 16 px) at the left,
the title after it, and the close button of 16 × 14 px at the right end. A
long title stops before the elements at the right.

**DC3. The colors of the title bar.** The focused window has a gradient
from `active_color_1` to `active_gradient_color` with `active_text_color`;
an unfocused window has the `inactive_*` colors; the glyph of the button
has `buttons_color`. A window of a sandbox uses the theme of its sandbox
(`SB5`); a theme without a gradient color gives a flat caption.

**DC4. The sandbox name in the title bar.** A window of a sandbox shows
the name of the sandbox (or the warning of `SB3`) before the close button,
on the color of `SB4`; the name goes when it does not fit.

**DC5. The close button.** A press on the close button shows it pressed;
a release on it closes the window (`WS14`); a release elsewhere does
nothing.

**DC6. A window that does not close.** A click on the close button 2 s or
more after the last close request runs `kill_prompt` with the rows "Kill
it" and "Cancel" (`{title}` is "<title> does not close"). With "Kill it",
the process gets SIGKILL when its start time is still the one of the
click; kwm never kills Xwayland, the Sentry of gVisor (`runsc`), river or
itself.

**DC7. The flat border.** `border.style = .flat` is one color of
`border.width`; river draws it, except around a window with a title bar,
where kwm draws it so it goes around the title bar too.

**DC8. The raised border.** `.raised` is the window border of Windows: a
raised outer edge (face, frame) and a raised inner edge (highlight,
shadow), with the colors of `border.raised` or of the keys of `TH2`. A
border of 3 px or more has an outline of 1 px outside: `outline` gives it
to all windows, to the windows of sandboxes, to the windows with client
side decorations, or to none; the bottom and the right lines take the
corners.

**DC9. The margin of client side decorations.** `csd_margin` is the space
on each side between a tiled window with client side decorations and its
place, so the frame of the client goes into the margin and the border.
With the raised border, kwm draws only the outline around such a window.

**DC10. The colors of the border.** The border has `border.color.focus`
or `.unfocus`. A window of a sandbox has the color of its sandbox (`SB4`;
with the raised border, the outline), or the warning color; a window of
the host has the color of the "host" block.

**DC11. The swallowing border.** A window that swallowed a terminal
(`WS10`) has a ring of `border.color.swallowing` outside its border; a
tiled window gives up one border width on each side for it.

## 12. The bar (BR)

**BR1. One bar per output.** Each output has a bar at the top or the
bottom (`position`); `show_default` shows it at start, and `toggle_bar`
shows or hides the bar of the focused output. Its height is the largest of
the font height and `min_height`; the text is in the vertical center.

**BR2. The areas.** From the left: the tags, the mode, the layout, the
title. From the right edge: the `end` widgets, the tray, the `right`
widgets, the status text. The title ends where the status text, or the
`right` widgets, begin.

**BR3. The colors of the bar.** `scheme` gives the normal and the
selected colors (the selected tag, the title of the focused output).
`gtk_colors` takes them from the keys of `TH2` and follows the theme;
`override_colors` then changes the colors of one area, mode or layout.
`tags.empty_fg` (or `bar_empty_text_color`) is the text of a tag without
windows.

**BR4. The tag cells.** A cell is a square at least as wide as the bar is
tall. A shown tag has a square mark in place of its label, in every
layout. A tag that is not shown has its label, in the empty color when it
has no window.

**BR5. The clicks on a tag.** `tags.click` gives an action for each
button; `set_output_tag`, `toggle_output_tag`, `set_window_tag` and
`toggle_window_tag` get the tag of the cell (the defaults: left shows the
tag, right toggles it on the output, middle toggles it on the window).

**BR6. The mode area.** `mode.tags` gives a label for each mode; an empty
label hides the area in that mode. A click runs `mode.click` (the default
returns to "default").

**BR7. The layout area.** With `bar.layout`, the area shows the text of
the layout of the tag; `{{}}` in the text is the number of tiled windows
that show, and `{{text}}` is that number or `text` without windows. `null`
(the default) removes the area: the bar shows no layout.

**BR8. The title area.** The area shows the focused window of the output.
With `only_without_title_bar`, it shows only when that window has no title
bar of `DC1` (client side decorations, maximized, fullscreen, filling the
output). With `icon`, the icon of the program (`TH3`) comes first; a box
marks a sticky window and a hollow box a floating one; a window of a
sandbox shows the name of the sandbox on its color at the right end. A
click runs `title.click` (the default: `zoom`).

**BR9. The caption look.** With `caption`, the title area has the colors
and the gradient of the title bar of the window (`DC3`, the theme of its
sandbox), focused when the output has the focus; without it, the colors of
`BR3`.

**BR10. The status text.** `status.data` is a text, the standard input or a
FIFO; each read replaces the text (at most 256 bytes, the end trimmed), and
the end of the file stops the reads. `^#RRGGBBAA` in the text changes the
color of what follows and `^#!` restores it. The widgets (section 14) take the
place of the status.

**BR11. The update of the bar.** The dynamic part of the bar (the mode,
the layout, the title, the status, the widgets, the tray) is a
desynchronized subsurface: a change shows at once, without a manage
sequence (`FD2`). The tags and the background change in a render
sequence.

**BR12. The window of the title area.** A maximized window, or one that
fills the output (`DC1`), on the shown tags of the output holds the title
area, also while another window has the focus (a floating window above
it, `WS15`); of several, the one that had the focus last. Without one,
the area shows the focused window (`BR8`). This refines `BR8`.

## 13. Tooltips (TT)

**TT1. One tooltip.** kwm has one tooltip for all outputs: a layer surface
on the overlay layer (a shell surface without wlr-layer-shell), in the
colors of the bar, that shows `bar.tooltip_delay` ms (500; 0: at once)
after the pointer comes on an element with a tooltip.

**TT2. Click commands.** A line of a tooltip can have a shell command.
Then the tooltip is below the pointer, next to the bar, and stays 300 ms
after the pointer leaves the element, so the pointer goes straight down
into it; the line below the pointer has the inverse colors, and a left
click runs its command.

**TT3. The place.** The tooltip is at the right of the pointer, so the
pointer does not cover it; below the pointer when it does not fit there,
or when it has click commands (`TT2`). It never exceeds the output.

**TT4. Colored lines.** A line that starts with `^#RRGGBBAA` has that
color; `^#!` at the end of a line is not shown.

## 14. Widgets (WG)

**WG1. Widgets.** `bar.right` and `bar.end` hold up to 16
widgets each; a widget updates at its `interval` and shows a tooltip
(`TT1`). Each widget takes the click options of waybar (`on_click`,
`on_click_right`, `on_click_middle`, `on_scroll_up`, `on_scroll_down`:
shell commands); a wheel step of 15 units runs the command one time.

**WG2. The meters.** `memory` and `cpu` show a value as two braille cells
with 17 levels (`braille`) or as a percent. From `warning` (70) and
`critical` (90) percent, the text has that color; the tooltip has the
value.

**WG3. The gauge.** `gauge` draws up to four vertical bars (memory, CPU),
each as tall as a tray icon, with a column for each core in the CPU bar.
The border is the text color at 35 %, the fill the text color at 80 % or
the warning or critical color; two bars share the border between them.

**WG4. Temperature.** `temperature` shows the hottest sensor of
`/sys/class/hwmon` as a meter between `low` (40) and `high` (80) °C, or in
degrees; it hides without a sensor or below `show`. `ignore` skips hwmon
devices by name; `nvidia_smi` adds the NVIDIA GPUs, not while they sleep.
The tooltip lists all sensors.

**WG5. Clock.** `clock` shows the local time in a strftime `format`, with
a strftime `tooltip`.

**WG6. Disk.** `disk` shows the smallest free space of the file systems:
the one of `path`, or all the mounted file systems on a block device or in
a ZFS pool, without the boot partition and the read-only images. It shows
from `show` percent used, or below `alert` bytes free (then critical); the
tooltip has a line for each file system; `zfs` reads the space of a pool
from `zfs list`.

**WG7. Battery.** `battery` shows on battery and while the battery charges,
with the percent below 100; it hides when the power is connected and the
battery does not charge. On battery, it has the warning color at `warning`
(20) percent or less and the critical color at `critical` (10); the tooltip
has the capacity, the power, the status and the cycles.

**WG8. Network.** `network` shows `format` with `{ifname}`, `{ipaddr}`,
`{down}` and `{up}` (bytes per second), or `format_disconnected` when the
interface is down or has no default route.

**WG9. Script widgets.** `script` runs a shell command; each line that it
writes is the new text, or a JSON object with `text`, `tooltip`, `class`
(one or a list), `icon` (a symbolic icon of `TH3`, in the color of the
class) and `tooltip_on_click` (a command for each tooltip line, `TT2`).
With `interval` the command runs again at that interval; with `interval =
0` it runs on and writes a line for each change, and when it stops the
widget hides and the command starts again 30 s later. A widget without
text and icon hides; kwm stops the process group of the script at a
reload and at exit.

**WG10. The classes.** `critical`, `warning` and `accent` give a color, in
this order of precedence. `blink` makes the widget flash each 150 ms;
`badge` fills the widget with the color and writes the text in
`badge_text` (white), and a flashing badge changes between its fill and no
fill. `blink` or `badge` without a color class is critical (red).

**WG11. The NVIDIA GPUs without a process.** This refines `WG4`:
with `nvidia_smi`, kwm reads the name and the temperature of each NVIDIA GPU
from NVML, the library of the NVIDIA driver, in a thread of its own, and
starts no process for them. kwm loads the library one time, at run time:
without an NVIDIA GPU, without the library or without the driver, the widget
shows only the hwmon sensors, and kwm logs each cause one time. An update
asks for a reading only while an NVIDIA GPU is awake, and only when no
reading runs. Each reading opens NVML, reads it and closes it, because an
open NVML keeps the GPU awake. An error of NVML (for example a library of
another version than the kernel module) gives no GPU readings until a
reading that succeeds. The claims are in `proofs/nvml-session/`, the
headless test is `nix/test-nvml.sh`; the feature has no look, thus no
playground step.

## 15. The tray (TR)

**TR1. Watcher and host.** kwm asks for the name
`org.kde.StatusNotifierWatcher` in the queue of the name: with it, kwm is
the watcher; while another program has it, kwm is a host of that watcher.
In the two cases kwm keeps the items and their properties; a call to an
item times out after 5 s.

**TR2. The items.** An item shows when it has reported its properties; a
passive item shows only with `show_passive`.

**TR3. The icons.** The icon of an item is `name-symbolic` in
`tray.icon_theme` (and the themes it inherits, and hicolor), else the
regular icon in the `IconThemePath` of the item, hicolor and the pixmaps,
else its pixmap; an item that needs attention uses its attention icon
first. A symbolic icon is in the text color and 1 px smaller on each side;
an item without an icon shows the first letter of its name. `icon_size`
(0: the bar height), `spacing` and `saturation` (1 colored, 0 gray) apply.

**TR4. The collapse.** With `collapse`, the bar shows only the items with
a symbolic icon and the items that need attention, and all items while the
pointer is on the tray; an item that needed attention does not hide again
unless its icon is symbolic; with no such item, the bar shows the last
item, so the pointer has a target.

**TR5. The order.** The items that the collapse hides come first, then
the items without a symbolic icon, then the items with one; in each group,
by the name of the program.

**TR6. The tooltip of an item.** The tooltip (`TT1`) is the title of the
tooltip of the item, else its title, else its ID, then the text of the
tooltip without its HTML markup.

**TR7. Clicks and scroll.** A left click calls `Activate` (or the menu when
the item has only a menu, or when `Activate` is unknown), a middle click
`SecondaryActivate`, a right click the menu; a wheel step sends `Scroll(±1,
"vertical")`.

**TR8. The menus.** A menu of kwm is a GTK 3 menu, as the menus of the
tray in waybar and in the panel of Xfce: kwm starts the program `kwm-menu`,
next to its executable, for each menu, and the program stops when the menu
closes. The menu has the GTK theme, the icon theme and the color scheme
that kwm follows at that time (`TH1`, `TH3`, `TH4`), also when the session
gives GTK no settings, and GTK draws it as every menu of the theme. It
shows at the item: below a top bar or above a bottom bar, starting at the
left edge of the icon, or ending at its right edge when the icon is nearer
to the right edge of the output. The menu of an item is its dbusmenu, as
libdbusmenu shows it: an entry with its icon beside its label, a submenu
that opens beside the menu, the state of a check or radio entry, a
disabled entry that cannot be chosen, separators; the item gets the events
of the entries and of the submenus from libdbusmenu ("clicked", "opened",
"closed"). The keyboard moves as in every GTK menu, and a click or Return
chooses an entry. One menu shows at a time; it closes on Escape, on a
choice, on a click outside it, and when the item goes; kwm then sends
"closed" for the menu. An item without a dbusmenu gets `ContextMenu`. The
menu of the actions of a notification is the same menu, with one
entry per row that kwm gives. The menu is drawing and protocol, with no
decision rule: its check is the headless tests of the tray
(`nix/test-tray.sh`) and of the notifications (`nix/test-notify.sh`), in
place of a Rocq claim.

## 16. Sandbox capabilities (SC)

**SC1. The label.** With `sandbox.label`, a window of a sandbox without a
title bar (`DC1`) and not fullscreen shows the name of the sandbox at its
top right corner, 24 px from the side so it does not cover the close
button of the client, on the color of `SB4`. A click on the label moves it
to the other top corner. A window of the host has no label, and the label
goes when the bar shows the name (`BR8`).

**SC2. The tooltip of the name.** The pointer on the name of a sandbox,
in the bar (`BR8`), in a title bar (`DC4`) or on the label (`SC1`), shows
the tooltip of the sandbox below the pointer (`TT1`).

**SC3. The capabilities.** The tooltip has the name and the description of
the sandbox, its backend, and what the sandbox allows from its block of
the configuration file: the options that are true (`gui`, `nvidia`), the
access modes that are not `none` (`ssh read`, `zed write`) and the lists
(`paths: ~/code`). The values that only describe the sandbox (color,
theme, files, environment) do not show.

**SC4. The processes.** The tooltip then has the output of `sandbox ps
NAME` on the host: the process tree of each unit of the sandbox. kwm
starts the command when the tooltip shows and does not wait: the tooltip
shows `processes: ...` until the output comes; a line stops at 120
characters.

**SC5. The mounts.** While Alt is down, the tooltip shows the mount points
of the process of the window in place of the processes, from
`/proc/<pid>/mountinfo`: a tree by path, `ro` for a read-only mount, and
the type of a file system without a device. The mounts of a gVisor sandbox
are inside its kernel and do not show. River tells kwm about Alt only while
the pointer is on the name: push Alt after the pointer is there.

**SC6. The tooltip of a warning.** The tooltip of the warning of `SB3`
tells what the cgroup and the security context gave, then the information
of the sandbox of the cgroup.

## 17. Drag, drop and resize (DR)

**DR1. A move by the title bar.** A press on the title bar (`DC2`) of a
floating window moves it at once. A tiled window that the pointer moves by
its title bar, or by its title in the bar (`BR8`), becomes floating when
the pointer goes farther than `drag.float_distance` (32 px; `null` keeps
it tiled); a maximized window leaves that state, a window that filled the
output gets its remembered size or two thirds of the area, and its title
bar is under the pointer. A fullscreen window does not move.

**DR2. A drop at an edge.** A floating window released within
`drag.tile_edge` (8 px; `null`: never) of an edge of the output becomes
tiled: at the edge of the master area, or on the bar of the output, as a
master window; at the opposite edge, as the first window of the stack; at
the two other edges, it stays floating. A layout without a master side
(grid, scroller) takes the left side; at a corner, left and right win.

**DR3. The preview.** While the pointer holds a window at such an edge,
the other windows show their places after the drop, and a placeholder (the
fill and the outline of `drag.preview`) shows the place of the window
above all windows; `preview = null` shows nothing.

**DR4. The master count after a drop.** A drop starts from the number of
master windows that the layout shows (at least 1); a new master window
increases `nmaster` only when the stack has windows (`LY11` has the
decrease).

**DR5. A resize by the border.** A press on the border of a floating
window moves that edge, or the two edges within 16 px of a corner, with
the pointer. For a tiled window in tile or deck, only the edge that faces
the next column moves: `mfact` changes, the heights do not; the other
layouts do not resize from the border. The limits of `WS12` apply, each
column keeps the minimum width plus the border, and an axis whose minimum
hint is the maximum does not move.

**DR6. The resize of a client.** A client with client side decorations
asks for a resize from its frame; kwm applies the rules of `DR5`.

**DR7. The pointer operation.** A move or a resize by the pointer (`DR1`,
`DR5`, `BD3`) is one operation of the seat, and one window owns it; river
runs the operation until kwm ends it in a manage sequence, also after the
window closes. The operation ends when the pointer buttons go up, and when
its window closes: kwm then ends it in the next manage sequence. A change
of the focus during the operation does not change its window, a second
operation does not start while one runs, and an event of an operation
that reaches kwm without one changes nothing. (This is the seat operation
of sway, the grabbed view of labwc and the cursor mode of river: the
compositor side holds the target, and the end of the target cancels the
grab.)

## 18. Grouping windows of the same sandbox (HW)

**HW1. Host windows.** [spec] With `tabs.enabled`, a window is in a host
window exactly when it is not sticky (`TG10`), has server side decorations
with a title bar (`DC1`), is verified (`SB2`: in a sandbox, or on the
host) and has no warning (`SB3`); tiled or floating. A host window is the
window of one sandbox, or of the host, in the layout, tiled or floating
with all its tabs, with a tab for each window in it; a window alone in a
host window has one tab; a fullscreen tab stays a tab. The windows of the
host share host windows as the windows of one sandbox do, and never with a
window of a sandbox: in this section, the host counts as the sandbox of
its windows. A sticky window is a regular window with the title bar of
`DC2`.

**HW2. One place in the layout.** Only the active tab of a host window
shows; the hidden tabs do not show, the layouts and `FO2` skip them, and
the tabs are next to each other in the list of windows, so the host window
takes one place. All tabs keep the geometry of that place, so a tab shows
at once when it becomes active.

**HW3. A new window joins.** A new window joins the host window of its
sandbox that had the focus last among those on its output, with exactly
its tags and its floating state, and visible; else it gets a host window
of its own. A window rule that gives other tags (`RL2`) keeps them, in a
host window of its own.

**HW4. The active tab.** A new tab goes after the active tab and becomes
active; the focus of any tab (`FO`) makes it the active tab and shows it.

**HW5. A tab closes.** When the active tab closes, the next tab shows and
gets the focus; without a next tab, the previous tab; when another tab
closes, the active window stays. The host window goes with its last tab,
and then `FO9` gives the focus. This refines `FO9`.

**HW6. The keyboard.** `tab_focus` shows and focuses the next or the
previous tab, around the end (Super+Alt+Right/Left, Super+]/Super+[). `tab_detach` gives
the window a host window of its own next to the one it left, when the host
window has two tabs or more (Super+Alt+Down). `tab_attach` makes the window
a tab of the next or the previous visible host window of its sandbox on
the output, in the order of the layout, after its active tab
(Super+Alt+Up).

**HW7. The tab bar.** [spec] The title bar of a host window is a tab bar
of 23 px, also with one tab: the lone tab shows as a tab, so its drag and
its drops are those of a tab. The tab bar is the tab
control of Windows: the tag first (the name of the sandbox on its color,
or `host` on a neutral color of the theme for the windows of the host,
dimmed when unfocused), then a tab for each window with its icon, its
title and the room of a close button. A
tab is 48 to 220 px wide; when the tabs do not fit, the wide tabs share
the width. The active tab starts 1 px above the others, is 2 px wider on
each side and joins the page below it. An inactive tab, its edges too,
blends with the caption behind it, and the pointer lightens it. The
pointer on the tag shows the tooltip of `SC2`; the tooltip of the tag `host` says only that the window
runs on the host, and the title area of the bar (`BR8`) and the title bar
(`DC4`) keep no name for it: only the tag names the host.

**HW8. The close button of a tab.** Only the active tab has a close
button: flat, raised when the pointer is on it, pressed while the button
is down; it closes the window of the tab, with `DC6`.

**HW9. The pointer on the tabs.** A press on a tab shows its window, and
starts a move of it (`DR7`) only when that window can move: a fullscreen
or a maximized tab shows and stays (`DR1`). A drag along the tab bar moves
the tab to the gap nearest to the pointer, and it stays active; a drop at
a gap next to the tab changes nothing. A drag farther than
`drag.float_distance` out of the tab bar takes the tab out: its window
floats at the size it had, never maximized, and leaves the host window
(`DR1`).

**HW10. The targets of a drop.** [spec] A window that the pointer moves
(a tab taken out, or a window moved by its title bar) can go into a host
window that can take it: the same sandbox, the same tags, visible, and
the moved window in a host window when it is tiled (`HW1`). Over the
title bar of such a host window, a mark of 2 px shows the gap of the tabs,
and the drop makes the window a tab there, active and focused, with the
tags of the host window. Over any other window, there is no target:
`DR2` applies.

**HW11. Floating, sticky and swallow.** [spec] A window that changes its
floating state gets a host window of its own. A window that becomes sticky leaves
its host window, and one that stops being sticky gets one of its own. A
swallowed window (`WS10`) is in no host window: the swallower takes its
tab, in its place, as the active tab; the end of the swallow (`WS11`) puts
the terminal back as a tab after the swallower. Thus every tab of a host
window shows when it is the active tab and the tags of the host window
show.

**HW12. A host window without a title bar.** [spec] A maximized host
window, or one that fills the output, has no title bar (`DC1`): the title
area of the bar (`BR8`, `BR12`) shows the tag and the tabs in the look of
`HW7`, also with one tab; the bar is as tall as a tab bar (23 px; the floor
of `BR1` stays). A click on a tab there focuses it; the close button of the
active tab closes it.

**HW13. Without tabs.** With `tabs.enabled = false`, no window has a host
window: each window has the title bar of `DC2`, and the bar has no
minimum of 23 px.

**HW14. Panes.** A host window holds a tree of panes, as the
split tree of Ghostty: a node is a pane (its tabs and its active tab) or
a split of two nodes, side by side or one above the other, with the share
`ratio` of the first node. A host window starts with one pane; `HW2` to
`HW13` describe that pane. With more panes, each pane shows the client of
its active tab, and the rules of the tabs (`HW4`, `HW5`, `HW8`, `HW9`)
apply to the tabs of each pane.

**HW15. The places of the panes.** The panes divide the
place of the host window: the first node of a split gets round(ratio ×
(size − 4)) px, and a band of 4 px lies between the two sides; between
two panes of the top row the band goes up through the title bar; each
side keeps at least 40 px. The pointer on a band is a sizing pointer, and
a drag of the band changes the ratio within these limits.

**HW16. The rows of tabs of the panes.** The title bar of
the host window holds a row for each pane of the top row of the tree, over
the width of the pane, with the tag of the sandbox in the first row; the
bands go up through the title bar (`HW15`), so the rows and the bands span
the width of the host window. A pane below the top row has
its row inside its place, at its top; with `split_tabs = bottom` of the
playground only, at its bottom, below the client, with the tabs upside
down. A row shows the tabs of its pane, also one tab (`HW7`). Every pane
keeps its row, with or without the focus. The row of a pane is the title
bar of its active tab: a press on a tab of it moves or takes out that tab
(`HW9`).

**HW17. The focus of the panes.** One pane of a host window
has the focus; the focused window of kwm is the active tab of that pane,
and the focus of a tab (`FO`) focuses its pane. The row of the focused
pane has the active colors of `DC3`, the other rows the inactive colors.
The active tab of another pane shows in its pane, without the focus:
the layouts and the focus stack skip it (`HW2`), and a click on it focuses
it (`FO`). The client and the row (`HW16`) of the active tab of every pane
take the pointer, with or without the focus, and the focus by the pointer
(`FO6`) applies to each pane: a press on it, or the pointer on it with
`sloppy_focus`, focuses it. The keyboard of the tabs (`HW6`) acts on the
focused pane: `tab_focus` goes around its tabs, and `tab_detach` needs two
tabs or more in the host window. A host window is one window in the
stacking order: when a window of it is raised (`FO6`), all its panes and
tabs go above the other windows of their layer together, the raised one
on top, so no other window comes between its panes. This is a rule of
the protocol without a new look: a Zig test (`tabs.zig`) and the headless
test `nix/test-floating-panes.sh` verify it in place of a Rocq claim.

**HW18. A drop on a pane.** A tab taken out by a drag (`HW9`, also the
lone tab of a host window) that `HW10` allows, over the client of a pane
of a host window that can take it: nearer than 30 % of the width or the
height to an edge, an overlay shows half of the pane at the nearest edge
(the accent color of `widget_colors`, as the drop overlay of Ghostty), and
the drop splits the pane there: the window gets that half as a new pane
with one tab, the pane keeps the rest. Nearer to the center, the overlay
covers the pane, and the drop makes the window a tab of that pane, active
and focused. On its own pane (the pane that a tab left by the drag, `HW9`),
a drop at an edge splits it the same way, and a drop at the center gives
the window a host window of its own. A window moved by its title bar or
by the pointer binding has no target on a pane: only on a tab bar
(`HW10`). A new pane is never maximized (`WS8`), and the drop makes the
window tiled or floating as the host window (`HW10`).

**HW19. A pane goes.** When the last tab of a pane goes (a
close, a tab taken out), the pane goes, and its sibling takes the place of
their split; when it was the focused pane, the first pane of the sibling
gets the focus. When the last pane goes, the host window goes (`HW5`).

**HW20. A maximized host window with panes.** A maximized host window,
or one that fills the output, shows the rows of the panes of its top row
in the title area of the bar, and those panes have no row of their own
(`HW12`, `BR12`): each row over the part of the title area that is above
its pane, and the band between two rows above the band between their two
panes (`HW15`), so the rows line up with the panes below them; a pane
with no part below the title area has no row there, and the tag goes into
the first row that shows; a pane below the top row keeps its row inside
its place (`HW16`). A maximized host window, or one that fills the
output, is so with all its panes, and has one border around its place
(`HW15`). The maximize (`WS8`) of a tab of a floating host window under a
tiling layout tiles the host window with all its tabs, which keep it:
this refines `HW11`. The focus of another tab or of another pane of a
maximized host window (a click, a key, the pointer with `sloppy_focus`)
keeps the host window maximized, and a tab that leaves it is not
maximized: the host window stays maximized with the tabs that stay. This
refines `WS8`.

**HW21. A move of the host window.** A press on the tag or on the
empty part of the tab bar, or the pointer binding that moves a window
(`BD3`), moves the host window with all its tabs, as `DR1` moves a window:
a tiled host window floats with all its tabs when the pointer goes farther
than `drag.float_distance`, at the size it had, and a floating host window
released at an edge of the output (`DR2`) is tiled with all its tabs; the
tabs keep their host window, and the active tab stays active. `flex`
(`LY13`) floats and tiles a host window the same way, with all its tabs.
Only a press on a tab moves the tab alone (`HW9`), and a drag of the title of a window
in the bar (`BR8`, `DR1`) moves that window alone. A drag from the title
area of the bar while it shows the tag and the tabs of a host window
(`HW12`, `HW20`: the host window is maximized or fills the output) moves
the host window with all its tabs from the tag or from the empty part:
the maximized state (`WS8`) ends for the host window and all its tabs,
they float as one host window at the size and the place of `DR1`, no tab
leaves, and the active tab stays active. A drag of a tab there moves
that tab alone: a press on it shows it (`HW12`), and when the pointer
goes farther than `drag.float_distance` its window leaves the host window
and its maximized state and floats at the size and the place of `DR1`;
the other tabs stay in the host window, which stays maximized (`HW20`),
and the drops of `HW10` and `HW18` apply. A host window of one tab goes
with its tab, so the drag of its lone tab floats its window as the drag
of the host window does. The floating state of this rule has its
claims in `proofs/host-tabs/`; the end of the maximized state has a Zig
test and the headless test `nix/test-tabs.sh` in place of a claim, and
the rule has no look of its own. A press on the tag or on the empty
part of the row of any pane (`HW16`) moves the host window with all its
panes. This refines `HW11`: a window that changes its floating state with
its host window keeps it.

**HW22. A host window merges.** A host window that the pointer
moves (`HW21`) and releases on the tab bar of a host window that can take
it (`HW10`): all its tabs go into that host window at the gap of the drop,
in their order, the active tab stays active and gets the focus, the tabs
take the tags and the floating state of that host window, and the moved
host window goes. A host window of one tab merges as the drop of its
window (`HW10`). A host window with panes (`HW14`) has no target on a tab
bar: `DR2` applies. This refines `HW10`.

**HW23. The tags and the output of a host window.** A change of the tags
(`TG5`, `TG6`) or of the output (`TG12`, `TG13`) of a tab of a host window
applies to the host window: all its tabs take the new tags or the new
output, in their order, the active tab stays active, and the host window
stays one host window: no tab leaves it, and none joins another host
window.

**HW24. A middle click on a tab.** A middle click (a press and a
release of the middle pointer button on the same tab) on a tab of a host
window closes the window of that tab, as the close button of the active
tab does (`HW8`, `DC6`, `WS14`). It works on the active tab and on an
inactive tab, in the tab bar (`HW7`), in the row of a pane (`HW16`) and
in the bar of a maximized host window (`HW12`, `HW20`); when the active
tab closes, `HW5` gives the next tab. A middle press on a tab bar starts
no move and shows no tab (`HW9`, `HW21`). A release on another tab than
the pressed one, or off the tabs, closes nothing, and a middle click on
the tag or on the empty part of the tab bar does nothing. This is a rule
of the pointer protocol without a new look: a Zig test (`tabs.zig`) and
the headless test `nix/test-tabs.sh` verify it in place of a Rocq claim,
and it has no playground step.

**HW25. The focus through the panes.** `focus_iter` with `panes =
true` goes through the panes of the host window of the focused window
first: forward to the next pane, in the order of the panes from the left
or the top (`HW14`), backward to the previous pane. From the last pane
forward, from the first pane backward, or from a window without panes, it
goes to the next or the previous window of `FO2`; when that window is a
host window with panes, forward focuses its first pane and backward its
last pane. When `FO2` finds no other window, the focus goes around the
panes of its own host window; when `FO2` stops at an end (the scroller
without wrap), the focus stays. Thus the panes of the host windows that
show and the other windows that show are one cycle: a step forward then a
step backward comes back. The focus of a pane is the focus of its active
tab (`HW17`), and `skip` of `FO2` applies only to the windows. Alt+Tab
and Alt+Shift+Tab. This refines `FO2` and `HW17`. It has no look, thus no
playground step; the headless test `nix/test-panes.sh` runs it.

## 19. Present a window (PR)

**PR1. PresentAppId.** A program that is not the client of a window, or a
client without an activation token, cannot ask for the focus of the window. `PresentAppId(app_id)` on
`io.github.menduz.kwm.Windows` (`FD5`) replies true when a window with
that app ID is on an output and not swallowed; in the next manage sequence
the output of that window shows its lowest tag (when it does not show the
window already) and the window gets the focus. Of the windows with the
app ID, the one that had the focus last; only the last request counts.

## 20. The keyboard overlay (OV)

**OV1. The long press of Super.** With `overlay.enabled` (and the build
option `-Doverlay`), in the default mode: Super goes down; at `delay` −
500 ms kwm starts `overlay.command` in a pseudo terminal; at `delay`
(2000 ms) a band shows at the bottom of the focused output, from edge to
edge; Super up removes it and stops the command. A binding before Super
goes up stops the sequence until the next press.

**OV2. The modifiers.** `{modifiers}` in the command is the modifiers that
are down (`Super+Shift`), or "" when only Super is down; when another
modifier goes down or up, the command starts again, and the band keeps
the old text until the new text comes. The default command is `kwm
bindings` (`BD8`), so the band lists the bindings with these modifiers.

**OV3. The look.** libghostty-vt reads the output of the command, and kwm
draws the cells with the font `overlay.font` (monospace with a bold face:
the chords are bold); the terminal is as wide as the output and
`max_height` of its height, and the band is as high as the rows with text,
with a top line. The colors are `fg`, `bg` and `accent` (palette entries 4
and 12), or the tooltip colors and `active_color_1` of `TH2`.

## 21. Notifications (NT)

doc/dunst.md is the full specification: the behavior of dunst 1.13.2 with
the values that nix-config gave it, and its defects repaired. The values
are constants in `src/lib/notify/constants.zig`; kwm has no settings for
the notifications.

**NT1. The server.** On the connection of `FD5`, kwm asks for
`org.freedesktop.Notifications` in the queue of the name: while another
server runs, kwm waits, and takes the name when that server stops. The
capabilities are `actions`, `body`, `body-hyperlinks`, `body-markup`,
`icon-static`, `persistence`, the synchronous hints and
`x-dunst-stack-tag`.

**NT2. Notify.** The actions keep the order of the client (an odd list
loses its last element). The hints give the urgency (low, normal,
critical; clamped), the progress (`value`; negative: none; above 100: a
full bar), the stack tag, an image (`image-path`, or raw `image-data`
with its size checked) and the colors of dunst (`fgcolor`, `bgcolor`,
`hlcolor`). A negative timeout is the timeout of the urgency (30 s for
low and normal, never for critical), 0 is never, a positive value is that
time; a missing app name is "unknown".

**NT3. IDs.** The first ID is 1, and each new notification gets the next
one. `replaces_id` of a shown or waiting notification takes its place and
its duplicate count, restarts its timeout when shown, and sends no
`NotificationClosed` for the old one; an unknown `replaces_id` is used, the
counter goes past it, and a history entry with that ID goes. The list is
sorted again after a replace.

**NT4. Signals.** `NotificationClosed(id, reason)` goes only to the client
of the notification, one time: 1 expired (also replaced by a stack tag or a
duplicate), 2 dismissed by the user, 3 `CloseNotification`; a notification
shown again from the history sends nothing. `ActionInvoked(id, key)` goes
only to the client while the notification is valid; then kwm gives the
focus to the window with the app ID of the `desktop-entry` hint, else to
the newest window of the process of the sender (`PR1`).

**NT5. The three lists.** Each notification is in exactly one list:
waiting, displayed (top to bottom) or history (oldest first). The waiting
and the displayed lists are sorted: critical, normal, low, then the older
ID first.

**NT6. Stack tags.** A notification with a stack tag and no `replaces_id`
takes the place of the displayed, else waiting, notification with the same
stack tag, the same app name and the same sandbox; the old one gets reason
1, the new one keeps its new ID and the old image when it has no icon of
its own. A sandbox cannot replace a notification of the host.

**NT7. Duplicates.** Without a match of `NT3` and `NT6`, a notification
with the same app name, summary, body, urgency, icon (by the hash of the
image, else the name) and sandbox is a duplicate: the count goes up by one
(or only the progress changes), the new one takes the place of the old one
(reason 1), and the count shows as `(N)` before the text.

**NT8. The update.** At each event and each timer: a closed or expired
displayed notification goes to the history, a paused one back to waiting;
the limit is 20, or 19 with a last row `(N more)` when more than 20 exist;
ready waiting notifications fill the display from the head; while the
display is full, the most important ready waiting notification takes the
place of a less important displayed one.

**NT9. Timeouts.** A timeout of 0 never expires. While the pointer is on
a notification, the timeouts of all displayed notifications halt and
continue with the time that stays. The timeout goes slower lower on the
screen: full speed for the first notification of the column, speed 0 at
the bottom of the output and below it, so a notification below the screen
does not expire before the user sees it.

**NT10. Pause.** One pause flag holds all notifications: the displayed
ones go back to waiting, new ones wait, and their timeouts start again
when they show. kwm pauses while the screen is locked (`BD5`), and the
pause stays until the user changes it.

**NT11. The history.** The history keeps 20 closed notifications; the
oldest goes first. "Show the last one" or "Show ID" puts one back into
the waiting list, and it does not expire; its actions are gone. The
history is in memory, and each entry gives the text, the category, the
icon, the urgency, the URLs, the sandbox, the progress and the wall clock
time.

**NT12. Close.** A right click, or a left click after the action, closes
that notification (reason 2); "close the top one" closes the first
displayed one; a middle click or "close all" closes all displayed
notifications, not the waiting ones; `CloseNotification` gives reason 3.

**NT13. The sound.** kwm plays `message.oga` one time for each
notification that arrives (new, a replace, a stack tag or a duplicate),
never when one shows again, and not while paused: the sound plays when the
notification shows.

**NT14. The text.** The summary is bold on the first line, the body below
(no empty line without a summary), at most 50000 bytes. The body has the
markup of dunst: `<b>`, `<i>`, `<u>`, `<s>`, `<br>`, `<a href>` (the URL
goes to the list), `<img>` (the alt text), the five named entities and
the numeric ones; other tags go away. Before the text: `(A)` with actions
and no buttons, `(U)` with URLs, the duplicate count; after it, the age
from 60 s. The text wraps at words, then characters, and a text too high
loses its middle to `…`.

**NT15. The look.** Each displayed notification is a layer surface on the
overlay layer at the top right of its output: 4 px from the right, the
first 24 px from the top, 4 px between two; 420 px wide, as high as its
content, at most 300 px. It has the frame of 2 px of a palette window of
Windows (the raised border of `DC8` without outline), a title row as the
title bar of the theme (the app name, the small close button of 12 × 10
px, the tag of the sandbox), the icon of 32 px at the left with the text
at its right, the progress bar of win-classic-theme (a sunken box of 18
px) when there is a progress, and the timeout bar: the 3 last rows inside
the frame, as wide as the time that stays.

**NT16. The colors.** A notification has the colors of a window of the
theme of its sandbox (`SB5`) or of the host (`TH1`): the body has the
window color, the title row the caption gradient (`DC3`), the frame, the
buttons and the progress bar the window color with the 3D edges, the text
black or white by contrast, and the progress the accent color of the bar.
A critical notification flashes as a blink badge of `WG10`, at the same
time and in the critical color, until the pointer was on it one time; a
color hint of the client wins over the two phases.

**NT17. The sandbox of a notification.** kwm takes the sandbox from the
cgroup of the process that sent the notification (`SB1`), never from the
text or the hints; a notification of a sandbox shows the tag of `SB4` in
its title row, and a notification of the host has none.

**NT18. Icons.** The icon is the raw image, else `image-path`, else
`app_icon` (with the alias of the YubiKey detector): a `file://` URI or a
path (not for a sandbox), else a name in the icon theme of `TH3`. It
scales to 32 px on its larger side, and its hash is its identity for
`NT7`.

**NT19. The output.** A notification gets the current output when it
shows first and stays there; each output has its own column, above a
fullscreen window.

**NT20. Buttons.** A notification has a button for each action but
`default` (the action of a click on the body), as a dialog of
win-classic-theme: in the bottom right corner, in the order of the actions,
as wide as its label and at least 75 px, more rows when they do not fit;
no buttons with only `default` or with more than 16 actions. A pressed
button has the inverted bevel and its label moved one pixel.

**NT21. The action of a notification.** The action is `default`; else the
one action; else a menu of the actions, as a menu of a tray item (`TR8`),
then of the URLs. Without actions, one URL opens with `xdg-open` and more
than one give the menu. The menu holds no lock: kwm checks that the
notification still exists when a line is chosen. A URL of a notification
of a sandbox opens in that sandbox.

**NT22. The pointer.** A button acts when it goes up. Left: on a button
(`NT20`) its action, else the action of the notification (`NT21`), then
close; middle: close all; right: close it. A touch is a left click; the
`(N more)` row has no action.

**NT23. The control methods.** On `io.github.menduz.kwm.Notifications`:
`CloseTop`, `CloseAll`, `Action(position)` (an error when there is none at
that position), `ShowLast`, `Show(id)`, `History` (newest first, only for a
caller on the host), `Remove(id)`, `ClearHistory`, the property `Paused`
(read and write) and the counts `Displayed`, `Waiting` and `History` with
`PropertiesChanged`.

**NT24. The repaired defects of dunst.** The IDs stay unique (D-1), the
swap of `NT8` finds a ready notification behind a blocked head (D-2), no
reload clears the pause (D-3), the sound plays one time (D-4), the order
compares times instead of a subtraction that overflows (D-5), the menu
holds no lock (D-6), and `Action` checks the displayed list (D-7).
proofs/dunst-queue has the model.

## 22. Activity (AC)

**AC1. The facts of river.** kwm binds `river_window_activity_v1`
of the river fork: river tells it when a client asks to activate a window
with an xdg-activation token, when the surfaces of a window hold an idle
inhibitor or stop to hold one, and the window of a handle that a client
exported with xdg-foreign. Without that global, the features of this
section that need it do nothing.

**AC2. The token of a notification.** When kwm invokes an action of
a notification (`NT21`, `NT22`), it first asks river for an activation
token and sends `ActivationToken(id, token)` to the client, then
`ActionInvoked`, as the notification specification says. The client can
then activate its window with the token; kwm keeps its tokens for 30 s.

**AC3. An activation with a token of kwm.** A request to activate a
window with a token that kwm made (`AC2`) presents the window, as
`PresentAppId` does (`PR1`): its output shows its tags, its host window
shows it as the active tab of the focused pane (`HW4`, `HW17`), and it gets
the focus; the token then is spent.

**AC4. Attention.** A request to activate a window with another
token does not move the focus: the window wants attention, unless it has
the focus. River forgets a token at its first use: a second request with
it reaches no window.

**AC5. The notifications of a window.** The windows of a
notification are the windows of the process that sent it; else the
windows of its sandbox, or of the host (`NT17`), whose app ID is the
`desktop-entry` hint; else the windows of that sandbox whose app ID is the
application name, without the case (and without the prefix `NAME: ` that
the bridge of a sandbox `NAME` adds).

**AC6. Busy.** A window is busy while its surfaces hold an idle
inhibitor (`AC1`), or while a lock of the Inhibit portal names it: the
portal backend calls `InhibitStart(id, window)` and `InhibitEnd(id)` on
`io.github.menduz.kwm` (`FD5`), with the window of the portal request
(`wayland:` and an exported handle), or, for a request without a window,
the process of the caller (`pid:` and its pid: all the windows of that
process); a lock of a window that river does not know names no window. A lock ends with `InhibitEnd`, and when the
connection that started it goes.

**AC7. Activity.** A window has activity when it wants attention
(`AC4`), when a notification of it comes (`AC5`), or when it stops being
busy (`AC6`), each time only when it does not have the focus. The
activity ends when the window gets the focus.

**AC8. The spinner.** A busy window shows a spinner in place of its
icon, in its title bar, its tab (`HW7`, `HW16`) and the bar (`BR8`,
`HW12`), also when icons are off: a ring of balls with one bright ball that
goes around it, as the throbber of the tabs of Firefox 3. The spinner turns
while the window is busy, and the icon comes back when it stops.

**AC9. The blink.** A tab of a window with activity, in a tab bar,
the row of a pane or the bar (`HW7`, `HW12`, `HW16`), blinks: every 500 ms
an inactive tab changes between its dim look and full opacity and full
saturation, and an active tab between its look and the dim look. A tag that has a window with activity and that its output does
not show blinks in the accent color of `widget_colors` (`BR4`, `WG10`).
The blink ends with the activity (`AC7`).

**AC10. A click without an action.** A click on a notification without
an action and without a URL (`NT21`, for example a notification of a
sandbox, whose bridge drops the actions) presents the window of the
notification (`AC5`) that had the focus last, as `AC3` does; without such a
window, nothing happens. The click still closes the notification (`NT22`).

## 23. Keyboard hints (KH)

The keyboard hints give each element that a click can use on the focused
output a short label, as the hints of vimium: a tap of Ctrl and Super
shows them, and the keys of a label act on its element as a left click.

**KH1. The tap.** [spec] With `hints.enabled`, in the default mode
(`BD4`): Ctrl and Super go down, in any order and with no other
modifier, and both go up again before 500 ms (a constant), with no key
and no button between. This tap shows the hints on the current output
(`TG1`). A key, a button, another modifier or a longer press is not a
tap; the long press of Super (`OV1`) does not change.

**KH2. The hint mode.** [spec] While the hints show, kwm is in the mode
"hints" (`BD4`), and no key reaches a window: a key of a label adds to
the typed keys, BackSpace removes the last typed key, and Escape,
BackSpace with no typed keys, a click, or a change of the current output
removes the hints. Then the mode before the tap comes back. A key that
continues no label does nothing.

**KH3. The elements.** [spec] A hint shows for each element of the
current output that a left click can use, that shows, and whose center no
window, bar or notification above it covers: the tabs (`HW7`, `HW12`,
`HW16`), the buttons of the title bars (`DC2`, `DC5`), the widgets of the
windows that the accessibility bus gives, the buttons and the
body of the notifications (`NT20`, `NT22`), and the tags, the widgets and
the items of the tray in the bar (`BR5`, `WG1`, `TR7`). The order of this
list is the priority of the elements; in one kind, the elements are in
the order of reading (top to bottom, then left to right).

**KH4. The labels of the tabs.** [verified, playground] A tab has a label of digits, in
the order of the digit row: 1 to 9, then 0. The tabs are in the order of
reading of their panes (the top left corner of the pane), then in the
order of the tabs of a pane. With 10 tabs or fewer, each tab has one
digit, in that order. With more tabs, each pane with tabs has one digit
in that order; the tab of a pane with one tab has that digit, and a tab of
a pane with more tabs has the digit of its pane and then the digit of its
place in the pane. Tabs after the tenth tab of a pane, and the tabs of the
panes after the tenth pane, have no digit label: they get letters, as the
other elements.

**KH5. The labels of the other elements.** [verified, playground] The other elements
have labels of letters from the key grid `hints.keys`: 3 rows of 10 keys
(`qwertyuiop`, `asdfghjkl;`, `zxcvbnm,./`). The output has a grid of 3
rows of 10 cells, and the cell in row r and column c has the key in row r
and column c, so the place of a key on the keyboard is the place of its
cell on the output. With 30 elements or fewer, each element has one key:
the element of the highest priority in each cell has the key of its cell,
and then each other element, in the order of priority, has the free key
nearest to its cell. With more elements, a cell with one element gives it
the key of the cell, and the key of a cell with more elements is the first
key of the label of each of them; the cell then has the same grid of 3
rows of 10 cells, and the labels continue in it with the same rule. A
grid where all the elements are in one cell adds no key: the labels
continue in the grid of that cell. Elements that the grids cannot
separate (the same center) get labels of one length, in the order of
priority.

**KH6. No label starts another label.** [verified, playground] The labels are different,
and no label is the start of another label: when `VA` is a label, `V` is
not. Thus the keys of a label always name one element, and kwm needs no
key to end a label. A label of digits never starts a label of letters.

**KH7. The typed keys.** [spec, playground] After each typed key, only the hints
whose label starts with the typed keys show, with the typed part dim.
When the typed keys are a label, kwm acts on its element and
removes the hints. The case of a key does not change it, and the hints
show the keys in capitals.

**KH8. The action.** [spec] The action on an element is the action of a
left click on it, without a move of the pointer: a tab shows its window
and gives it the focus (`HW9`), a button of a title bar or of a
notification acts as at its release (`DC5`, `NT22`), the body of a
notification acts as `NT21`, a tag acts as `BR5`, a widget and an item of
the tray as `WG1` and `TR7`. A widget of a window gets the focus of its
window first, then the first action of its accessible object.

**KH9. The widgets of the windows.** [spec] At the tap, kwm asks the
applications of the windows of the current output on the accessibility
bus (AT-SPI) for their objects that show, can be used and have an action
(one request of the Collection interface for each application), with
their places in the window. The application of a window is the one with
the process of the window, and its frame is the one with the title of the
window. kwm shows all hints when each application answered, or after
150 ms (a constant); an answer after that time gives no hints. Without
the bus, or without an answer, the window has no hints of widgets.

**KH10. The accessibility bus of a sandbox.** [spec] The applications of
a sandbox (`SB1`) are on the accessibility bus of their sandbox, not on
the one of the host: kwm connects to the socket of that bus that the
sandbox gives the host (`hints.sandbox_bus`, with `{name}` for the name
of the sandbox), and finds the process of the window by its process ID in
the namespace of the sandbox. A sandbox never gets the accessibility bus
of the host or of another sandbox.

**KH11. The look.** [spec, playground] A hint is a small box with its label in bold,
in the colors of the tooltips (`TT1`, `TH2`), over the start of its
element (the left part of a tab, the center of a small element), inside
the output. Hints of near elements do not hide each other's labels.

## 24. Verification and tests (VF)

**VF1. Pure modules.** The rules of this document live in files without
Wayland objects (`tabs.zig`, `drag.zig`, `notify/queue.zig`, …), with
tests that `zig build test` runs; the files with Wayland objects
(`window.zig`, `seat.zig`, `context.zig`, `bar.zig`) only apply them.

**VF2. The headless tests.** `nix/test-*.sh` run kwm in a headless river
(`nix build .#checks.x86_64-linux.<name>`): maximize, focus, bar,
title-bar, drag, border-resize, offscreen, tray, gauge, badge, theme,
deck, csd-margin, tooltip, flex, overlay, sandbox-verify, notify, pinned,
tabs, panes, floating-panes, activity, and wm-restart (the restart key of
the river fork: Super+Ctrl+Alt+F12 runs `RIVER_WM_RESTART_COMMAND`, also
while kwm hangs). The tests of the sandboxes use a fake sandbox
(`KWM_TEST_SANDBOX_PROC`, `KWM_TEST_SANDBOX_CONFIG`).

**VF3. The Rocq models.** `proofs/host-tabs/` proves 47 claims on `HW1`
(a window of the host is in a host window as a window of a sandbox is),
`HW2` to `HW5`, `HW9` and the gaps of `HW10` (the merge rule, the active tab
after a close, a new tab and a drop, one host window per window, the join
with the tags of the window), on `HW21` and `HW22` (a host window
moved by the pointer, also from the title area of the bar while it shows
its tabs, floats, is tiled and merges with all its tabs), and
on `HW23` (a change of the tags of a tab moves its host window with all
its tabs, and the active tab stays).
`proofs/host-panes/` proves 24 claims on `HW14`, `HW15`, `HW17`, `HW18`
and `HW19` (a split adds the pane next to the pane that splits and keeps
the tabs, a removal takes only that pane and its sibling stays, the focus
of a tab focuses its pane, the places partition a split, the ratio keeps
the minimum of each side, a drop goes to the nearest edge or the center);
the rows and the bands (`HW16`, `HW20`) have Zig tests and the headless
test `nix/test-panes.sh`. `proofs/pane-cycle/` proves 8 claims on
`HW25` (a step of `focus_iter` with panes goes through the panes of the
host window, then into the next window at its first pane forward and its
last pane backward; a step forward then backward comes back; the panes
of the windows that show are one cycle). `proofs/visibility/` models the visibility
of a window (`TG2`, `TG10`, `WS10`, `HW1`, `HW2`): a sticky or a swallowed
window is in no host window, a window of the host is in one as a window
of a sandbox is (`HW1`), and the active tab of a host window on shown
tags shows (`HW11`); the Zig does not have the rules of the sticky and
of the swallowed window yet, and the model holds them as open findings. `proofs/pointer-op/` models the pointer operation of the
seat (`DR7`, `HW9`): the window that an event of the operation acts on,
and the end of the operation when its window closes. `proofs/dunst-queue/`
proves the queues of `NT5` to `NT12` and the defects of `NT24`.
`proofs/activity/` proves 12 claims on `AC3`, `AC4`, `AC6` and `AC7`
(a token of kwm presents a window, another one asks for attention; busy
with an inhibitor or a lock; activity without the focus, ended by the
focus).
`proofs/hints/` proves 17 claims on `KH4` to `KH6` (the digits of the
tabs, the key grid and its matching, the grid in a cell, and that no
label starts another label); its constants are those of
`hints/labels.zig`, and the tests of that file reject each mutant of its
decisions.
`./gate check` binds each model to the lines of the code.

**VF4. The playground.** `zig build playground` compiles `src/lib/` (the
module of kwm without Wayland objects: palette, border_strips, decoration,
title_row, tab_bar, tab_row, tag_mark, themerc, notify, hints) and
`src/playground/` to WebAssembly, and `playground/index.html` shows the
pixels: the look of `DC2`, `DC3`, `DC8`, `BR4`, `HW7`, `HW12`, `HW14` to
`HW20`, `NT15`, `NT16` and `NT20` comes from the same Zig that kwm runs,
and so do the labels and the boxes of the keyboard hints (`KH4` to `KH7`,
`KH11`: the elements are the parts of the screen that a click can use, a
`[label]` in the content of a window is a widget, and Ctrl+Space or a tap
of Ctrl and Super shows them); the pointer of the page follows
`src/playground/pointer.zig`: the
resize by the border of `DR5` with the edges and the sizes of
`border_resize.zig` and the minimum of `WS12` (the page has no layout:
every window with a border resizes as a floating one, and the sizing
pointer shows the edges under the pointer). The page has no copy of a
function of kwm. `zig build test` runs the tests of the playground.

**VF5. The screenshots.** `nix/screenshot.sh` renders the presets of the
border and the theme in headless river with fixed values, so each build
gives the same pixels; git shows the change of each image.

## 25. The graph of the sections

Each section uses only the sections before it. The arrows give the direct
dependencies.

    FD (foundations)
    CF (configuration)        <- FD
    BD (bindings and modes)   <- CF
    TG (outputs and tags)     <- BD
    FO (focus)                <- TG
    WS (window states)        <- FO, TG
    LY (layouts)              <- WS, TG
    RL (window rules)         <- LY, WS, TG, CF
    TH (theme)                <- FD, CF
    SB (sandboxes)            <- TH
    DC (decorations)          <- SB, TH, WS, LY
    BR (the bar)              <- DC, TH, TG, LY, FO
    TT (tooltips)             <- BR
    WG (widgets)              <- TT, TH
    TR (the tray)             <- TT, TH, FD
    SC (sandbox capabilities) <- SB, DC, BR, TT
    DR (drag, drop, resize)   <- DC, BR, LY, WS
    HW (host windows)         <- SB, DC, BR, DR, FO, TG, RL, SC
    PR (present a window)     <- FD, FO, TG, WS
    OV (keyboard overlay)     <- BD, TH
    NT (notifications)        <- FD, SB, TH, DC, WG, TR, PR, BD
    AC (activity)             <- FD, NT, PR, HW, FO, TG, BR, WG
    KH (keyboard hints)       <- BD, TG, OV, DC, HW, NT, BR, WG, TR, SB, TT, TH
    VF (verification)         <- all
