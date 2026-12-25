# Playground

The look of kwm in a browser: the desktop, windows with the raised border,
the title bar and the sandbox label, host windows with tabs and panes, the
bar, and the notifications. The Zig of kwm draws it: `zig build playground`
compiles `src/lib/` (the module of kwm without Wayland objects) and
`src/playground/` to WebAssembly, and the page shows the pixels. A change of
a control at the left changes the screen at once; a change of a Zig file
needs the build and a reload.

    playground/build.sh                 # writes playground/kwm-wasm.js, a second after the first run
    zig build playground                # the same, in the environment of the kwm package
    playground/gen-assets.sh            # one time: fonts and themes
    firefox playground/index.html       # no server: file:// is good

- The page has no copy of a function of kwm. In `src/lib/`,
  `decoration/title_row.zig` draws the title bar of a window,
  `tabs/tab_row.zig` the tab bar of a host window,
  `decoration/border_strips.zig` the raised border, `theme/palette.zig`
  gives the colors of a theme, `theme/themerc.zig` reads the themes,
  `bar/tag_mark.zig` the mark of the selected tag, and `notify/` the
  notifications: kwm draws with these files, on pixman
  (`src/wm/render/pixman_canvas.zig`); the playground draws with them on
  its canvas (`src/playground/canvas.zig`). When the look of kwm changes,
  these files change, and the playground follows.
- `src/playground/` is the part of the playground that kwm does not have:
  `scene.zig` (the windows and the notifications, and their JSON),
  `draw.zig` (the screen: the values of the scene to the files above, as
  window.zig, bar.zig and notify/view.zig do in kwm), `pointer.zig` (the
  hover, the clicks, the drags and the drops; the panes of a host window
  come from `lib/tabs/split_tree.zig`, `HW14` to `HW20` of FEATURES.md),
  `state.zig` (the controls
  of the page; the page builds its form from it), `themes.zig`, `font.zig`
  and `canvas.zig`. `zig build test` runs their tests, with a font of
  blocks (`playground/test.sh` runs only them and those of `src/lib/`,
  without the environment of kwm); `src/wasm/root.zig` is the wasm (the
  functions of the page), `playground.js` the page.
- The scene (the text box, and the presets of `src/playground/presets.zig`)
  has the windows and the notifications as JSON; the pointer changes it, and
  the text box follows. A host window has the tab bar with the tag also
  with one tab: the lone tab shows as a tab (`HW7`), so it drags and drops
  as a tab. Click a tab to select it, its close button to close
  it; drag a tab into a row of tabs of its cgroup to merge (a red frame:
  another cgroup, refused), onto an edge of a pane of its cgroup to split
  the pane (`HW18`), elsewhere for a new host window (a double click too);
  drag a window by its caption or its tag, with all its tabs (dropped on
  the row of a host window of its cgroup, its tabs go there, in their order,
  the active one active, `HW10`, `HW21`, `HW22`; a window with panes does
  not merge);
  drag the band between two panes to resize them, and the border of a
  window (an edge, or the two edges of a corner) to resize the window
  (`DR5`; the page has no layout: every window with a border resizes as
  a floating one, not below 200 × 100). The pointer on a tag
  shows a tooltip (in kwm: the capabilities and `sandbox ps`). `#hover=tag:0`,
  `#hover=tab:0:1` (the window 0, its tab 1; a pane: `0.2`),
  `#drag=0:1@640,300` (the pointer at the logical place 640, 300) and
  `#move=0@640,300` (the window 0 held by its tag there) show
  these states without a pointer, for a screenshot; `#focus=1` gives the
  window 1 the focus (`#preset=fullscreen&focus=1`: the floating dialog
  above the maximized host window has the focus, and the bar keeps the
  tabs of the maximized window, `BR12`); `#preset=splits` loads
  a scene (`#preset=splits&split_tabs=bottom`: the rows of the panes below
  the top row at their bottom, upside down).
- `gen-assets.sh` writes `assets.js` (not in git): the glyphs of the
  Terminus PCF fonts of nixpkgs, and the text of xfwm4/themerc of the GTK
  themes in XDG_DATA_DIRS. The browser cannot show a bitmap font, thus the
  page gives the wasm each glyph pixel by pixel, as fcft does. A font that
  is not Terminus comes from the browser, with antialiasing. Without
  assets.js, the two themes of the public win98/ repository.
- The inspector above the screen gives the pixel below the pointer: its
  place, its color, and the parts of kwm there (the regions of the canvas).
- A value in the URL wins over the saved values, for example
  `index.html#zoom=4&scale=240&prefer_dark=1`.
- Reference image: put a screenshot of kwm above the screen (opacity, or
  the difference blend) to compare the pixels.
- The Nix package `playground` (`nix build .#playground`) has the page with
  its wasm and assets.js, for a server or a browser.

Not the same as kwm: the icons are placeholders (no icon themes), and the
widgets of the bar are an approximation (`!` critical, `*` accent).
