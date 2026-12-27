//! The scenes of the playground: the presets of the page (`#preset=NAME`,
//! and the list under the scene). scene.zig reads them.

const std = @import("std");


/// The scene of the preset `name`. null: no such preset.
pub fn get(name: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, name, "default")) return default_scene;
    if (std.mem.eql(u8, name, "fullscreen")) return fullscreen_scene;
    if (std.mem.eql(u8, name, "splits")) return splits_scene;
    if (std.mem.eql(u8, name, "splits-fullscreen")) return splits_fullscreen_scene;
    if (std.mem.eql(u8, name, "host")) return host_scene;
    if (std.mem.eql(u8, name, "activity")) return activity_scene;
    if (std.mem.eql(u8, name, "hints")) return hints_scene;
    return null;
}


/// Windows and host windows: a tiled window with server side decorations
/// is a host window of its cgroup (its sandbox, or the host): the tag of
/// the sandbox, then a tab for each window of the cgroup in it.
pub const default_scene =
    \\{
    \\  "windows": [
    \\    {
    \\      "x": 24, "y": 64, "w": 560, "h": 330, "focused": true, "sandbox": true, "active": 2,
    \\      "tabs": [
    \\        {"title": "Workspace ~/code/kwm", "app": "ghostty", "content": ["$ zig build test", "All 412 tests passed."]},
    \\        {"title": "menduz/kwm: a window manager for river — Brave", "app": "brave", "content": ["github.com/menduz/kwm"]},
    \\        {
    \\          "title": "htop", "app": "ghostty",
    \\          "content": [
    \\            "  PID USER   PRI  NI  VIRT   RES S CPU% MEM%   TIME+  Command",
    \\            " 4120 usr     20   0  1.2G  210M S  2.0  1.3  0:42.11 ghostty",
    \\            " 4388 usr     20   0  3.9G  812M S  0.7  5.1  1:03.52 brave",
    \\            "",
    \\            "The active tab: the focused window of the sandbox.",
    \\            "Drag a tab: into a tab bar of the same sandbox to merge,",
    \\            "elsewhere for a new host window. Double click: a new window."
    \\          ]
    \\        }
    \\      ]
    \\    },
    \\    {
    \\      "x": 24, "y": 436, "w": 560, "h": 240, "sandbox": {"name": "web", "color": "#7a3e9d"},
    \\      "tabs": [
    \\        {"title": "Inbox — Brave", "app": "brave", "content": ["Another sandbox: a tab of code cannot come here."]},
    \\        {"title": "YouTube — Brave", "app": "brave", "content": []}
    \\      ]
    \\    },
    \\    {
    \\      "title": "nix build .#inmo", "app": "ghostty", "x": 612, "y": 64, "w": 230, "h": 160, "sandbox": true,
    \\      "content": ["A window of code with one tab:", "a tab bar with the tag and", "its lone tab (drag it to merge)."]
    \\    },
    \\    {
    \\      "title": "(client side decorations)", "app": "gtk", "x": 612, "y": 262, "w": 230, "h": 180, "decorations": "csd", "sandbox": true,
    \\      "content": ["GTK draws its own frame.", "kwm shows the sandbox label."]
    \\    },
    \\    {
    \\      "title": "Unlock Database - KeePassXC", "app": "keepassxc", "x": 600, "y": 480, "w": 250, "h": 190, "floating": true,
    \\      "content": ["A floating window of the host:", "a host window too (drop a", "tab on its title bar)."]
    \\    },
    \\    {
    \\      "title": "Preferences", "app": "keepassxc", "x": 880, "y": 480, "w": 240, "h": 190, "floating": true,
    \\      "content": ["Another floating window:", "drag it by its title bar onto", "the one at the left to merge them."]
    \\    }
    \\  ],
    \\  "notifications": [
    \\    {
    \\      "app": "Firefox", "summary": "Download complete", "body": "kwm-playground.tar.gz (2.4 MB) is in ~/Downloads.",
    \\      "actions": ["Open", "Show in folder"], "icon": true, "timeout": 30000, "elapsed": 9000
    \\    },
    \\    {
    \\      "app": "Claude Code", "summary": "Build done", "body": "The build of <b>inmo</b> is done. <u>12 files</u> changed.",
    \\      "sandbox": true, "timeout": 30000, "elapsed": 21000
    \\    },
    \\    {"app": "rsync", "summary": "Copy", "body": "3 of 7 files", "progress": 42, "timeout": 0},
    \\    {
    \\      "app": "yubikey-touch-detector", "summary": "YubiKey", "body": "Touch the key to sign the commit.",
    \\      "urgency": "critical", "icon": true, "timeout": 0
    \\    },
    \\    {"more": 3}
    \\  ]
    \\}
;

/// A workspace with one host window that fills the output (one window
/// with smart_gaps): no border, no title bar, and the bar holds its tag
/// and its tabs in place of the title.
pub const fullscreen_scene =
    \\{
    \\  "windows": [
    \\    {
    \\      "maximized": true, "x": 24, "y": 64, "w": 560, "h": 330, "focused": true, "sandbox": true, "active": 0,
    \\      "tabs": [
    \\        {
    \\          "title": "Workspace ~/code/kwm", "app": "ghostty",
    \\          "content": [
    \\            "$ zig build test",
    \\            "All 412 tests passed.",
    \\            "",
    \\            "The host window fills the output (one window with smart_gaps):",
    \\            "no border, no title bar. The bar holds the tag and the tabs in",
    \\            "place of the title; the active tab is joined to the window. A tab",
    \\            "dragged out of the bar gives a host window of the size of before,",
    \\            "not maximized (a second maximized window would hide this one);",
    \\            "the close button of the active tab closes it."
    \\          ]
    \\        },
    \\        {"title": "menduz/kwm: a window manager for river — Brave", "app": "brave", "content": ["github.com/menduz/kwm"]},
    \\        {"title": "htop", "app": "ghostty", "content": ["  PID USER   PRI  NI  VIRT   RES S CPU% MEM%   TIME+  Command", " 4120 usr     20   0  1.2G  210M S  2.0  1.3  0:42.11 ghostty"]},
    \\        {"title": "~/code/kwm — Zed", "app": "zed", "content": ["src/kwm/tab_bar.zig"]}
    \\      ]
    \\    },
    \\    {
    \\      "title": "Unlock Database - KeePassXC", "app": "keepassxc", "x": 430, "y": 300, "w": 420, "h": 170, "floating": true,
    \\      "content": ["A floating window of the host, above the", "maximized host window, also when that one", "has the focus (WS15)."]
    \\    }
    \\  ],
    \\  "notifications": [
    \\    {
    \\      "app": "Claude Code", "summary": "Build done", "body": "The build of <b>inmo</b> is done. <u>12 files</u> changed.",
    \\      "sandbox": true, "timeout": 30000, "elapsed": 21000
    \\    }
    \\  ]
    \\}
;

/// A host window with panes: a terminal at the left, and at the right a
/// browser above an editor. Drag a tab to an edge of a pane to split it.
pub const splits_scene =
    \\{
    \\  "windows": [
    \\    {
    \\      "x": 24, "y": 64, "w": 780, "h": 440, "focused": true, "sandbox": true, "pane": 1,
    \\      "tree": {
    \\        "layout": "horizontal", "ratio": 0.5,
    \\        "left": {
    \\          "active": 0,
    \\          "tabs": [
    \\            {
    \\              "title": "Workspace ~/code/kwm", "app": "ghostty",
    \\              "content": [
    \\                "$ zig build test",
    \\                "All 412 tests passed.",
    \\                "",
    \\                "A host window with panes (a split tree, as the one",
    \\                "of Ghostty). Drag a tab to an edge of a pane: it splits",
    \\                "there; to the center: it joins the tabs of the pane.",
    \\                "Drag the band between two panes to resize them."
    \\              ]
    \\            },
    \\            {"title": "htop", "app": "ghostty", "content": ["  PID USER   PRI  NI  VIRT   RES S CPU% MEM%   TIME+  Command"]}
    \\          ]
    \\        },
    \\        "right": {
    \\          "layout": "vertical", "ratio": 0.55,
    \\          "left": {
    \\            "active": 0,
    \\            "tabs": [{"title": "menduz/kwm: a window manager for river — Brave", "app": "brave", "content": ["github.com/menduz/kwm", "", "The focused pane: its row has the active colors."]}]
    \\          },
    \\          "right": {
    \\            "active": 0,
    \\            "tabs": [{"title": "~/code/kwm — Zed", "app": "zed", "content": ["src/kwm/split_tree.zig", "", "A lower pane: its row at its top,", "with its one tab."]}]
    \\          }
    \\        }
    \\      }
    \\    },
    \\    {
    \\      "title": "nix build .#inmo", "app": "ghostty", "x": 832, "y": 64, "w": 230, "h": 200, "sandbox": true,
    \\      "content": ["A host window of code", "with one pane."]
    \\    },
    \\    {
    \\      "x": 832, "y": 302, "w": 230, "h": 200, "sandbox": {"name": "web", "color": "#7a3e9d"},
    \\      "tabs": [{"title": "Inbox — Brave", "app": "brave", "content": ["Another sandbox: a drop", "here is refused."]}, {"title": "Mail — Brave", "app": "brave", "content": []}]
    \\    }
    \\  ],
    \\  "notifications": []
    \\}
;

/// The host window with panes fills the output: every pane keeps its row
/// of tabs inside; the bar shows the title.
pub const splits_fullscreen_scene =
    \\{
    \\  "windows": [
    \\    {
    \\      "maximized": true, "x": 24, "y": 64, "w": 780, "h": 440, "focused": true, "sandbox": true, "pane": 2,
    \\      "tree": {
    \\        "layout": "horizontal", "ratio": 0.5,
    \\        "left": {
    \\          "active": 0,
    \\          "tabs": [
    \\            {"title": "Workspace ~/code/kwm", "app": "ghostty", "content": ["$ zig build test", "All 412 tests passed.", "", "A maximized host window with panes: the rows", "stay inside the panes, and the bar shows the title."]},
    \\            {"title": "htop", "app": "ghostty", "content": ["  PID USER   PRI  NI  VIRT   RES S CPU% MEM%   TIME+  Command"]}
    \\          ]
    \\        },
    \\        "right": {
    \\          "layout": "vertical", "ratio": 0.55,
    \\          "left": {"active": 0, "tabs": [{"title": "menduz/kwm: a window manager for river — Brave", "app": "brave", "content": ["github.com/menduz/kwm"]}]},
    \\          "right": {"active": 0, "tabs": [{"title": "~/code/kwm — Zed", "app": "zed", "content": ["src/kwm/split_tree.zig"]}]}
    \\        }
    \\      }
    \\    }
    \\  ],
    \\  "notifications": []
    \\}
;


/// The host windows of the windows of the host (HW1): one with three tabs,
/// with the focus, one with one tab, and a host window of the sandbox code
/// apart from them; the tag of the windows of the host reads "host" on a
/// neutral color of the theme (HW7).
pub const host_scene =
    \\{
    \\  "windows": [
    \\    {
    \\      "x": 24, "y": 64, "w": 560, "h": 330, "focused": true, "active": 1,
    \\      "tabs": [
    \\        {"title": "Unlock Database - KeePassXC", "app": "keepassxc", "content": ["A window of the host: in no sandbox."]},
    \\        {
    \\          "title": "Home — Files", "app": "nautilus",
    \\          "content": [
    \\            "The windows of the host share host windows too (HW1):",
    \\            "a tab each, and the tag reads host on a neutral color",
    \\            "of the theme (HW7), not on a sandbox color.",
    \\            "",
    \\            "A tab of a sandbox cannot come here, and these tabs",
    \\            "cannot go into the tab bar of a sandbox."
    \\          ]
    \\        },
    \\        {"title": "Settings", "app": "gnome-control-center", "content": []}
    \\      ]
    \\    },
    \\    {
    \\      "x": 24, "y": 436, "w": 560, "h": 240,
    \\      "tabs": [{"title": "Terminal", "app": "ghostty", "content": ["Another host window of the host, without the focus:", "the tag is dim."]}]
    \\    },
    \\    {
    \\      "x": 612, "y": 64, "w": 230, "h": 200, "sandbox": true,
    \\      "tabs": [{"title": "Workspace ~/code/kwm", "app": "ghostty", "content": ["A host window of the", "sandbox code: apart", "from the host."]}]
    \\    },
    \\    {
    \\      "title": "(client side decorations)", "app": "gtk", "x": 612, "y": 302, "w": 230, "h": 160, "decorations": "csd",
    \\      "content": ["A window of the host with", "its own decorations: in no", "host window (HW1)."]
    \\    }
    \\  ]
    \\}
;


/// The spinner of a busy window and the blink of the tabs with activity
/// (AC8, AC9): Claude Code works in the first tab, Brave got a notification
/// in a hidden tab, and a terminal finished its task in the window without
/// the focus. `#activity_tags=3` blinks the tag 3; `#animate=true` turns
/// the spinners and blinks.
pub const activity_scene =
    \\{
    \\  "windows": [
    \\    {
    \\      "x": 24, "y": 64, "w": 600, "h": 330, "focused": true, "sandbox": true, "active": 2,
    \\      "tabs": [
    \\        {"title": "Workspace ~/code/kwm", "app": "ghostty", "busy": true, "content": ["Claude Code works: the spinner in place of the icon."]},
    \\        {"title": "Inbox — Brave", "app": "brave", "activity": true, "content": ["A notification of Brave came: the tab blinks."]},
    \\        {"title": "htop", "app": "ghostty", "content": ["The active tab."]}
    \\      ]
    \\    },
    \\    {
    \\      "x": 24, "y": 436, "w": 600, "h": 240, "sandbox": true,
    \\      "tabs": [{"title": "Workspace ~/code/mzde", "app": "ghostty", "activity": true, "content": ["Its task ended without the focus:", "the active tab of this window blinks."]}]
    \\    },
    \\    {
    \\      "x": 652, "y": 64, "w": 300, "h": 200,
    \\      "tabs": [{"title": "Video — mpv", "app": "mpv", "busy": true, "content": ["An idle inhibitor: busy."]}]
    \\    }
    \\  ]
    \\}
;

/// The keyboard hints (KH): host windows with tabs and panes, and the
/// widgets of GTK programs (`[label]` in the content: the objects that the
/// accessibility bus gives, KH9), more than 30 elements, thus labels of two
/// keys in the dense cells. `#preset=hints&hints=on` shows the hints.
pub const hints_scene =
    \\{
    \\  "windows": [
    \\    {
    \\      "x": 24, "y": 64, "w": 700, "h": 400, "focused": true, "sandbox": true, "pane": 0,
    \\      "tree": {
    \\        "layout": "horizontal", "ratio": 0.62,
    \\        "left": {
    \\          "active": 0,
    \\          "tabs": [
    \\            {
    \\              "title": "menduz/kwm: a window manager for river — Brave", "app": "brave",
    \\              "content": [
    \\                "[<] [>] [Reload] github.com/menduz/kwm [Star] [Menu]",
    \\                "",
    \\                "[Code] [Issues] [Pull requests] [Actions]",
    \\                "",
    \\                "README.md   [Edit] [Raw] [Blame]",
    \\                "",
    \\                "Tap Ctrl and Super (or Ctrl+Space): each element",
    \\                "that a click can use gets a label. The tabs get",
    \\                "digits; the other keys follow the place of the",
    \\                "element on the output. Type a label to click."
    \\              ]
    \\            },
    \\            {"title": "Inbox — Brave", "app": "brave", "content": ["[Compose] [Archive] [Delete]"]},
    \\            {"title": "YouTube — Brave", "app": "brave", "content": []}
    \\          ]
    \\        },
    \\        "right": {
    \\          "active": 0,
    \\          "tabs": [
    \\            {"title": "Workspace ~/code/kwm", "app": "ghostty", "content": ["$ zig build test", "All 412 tests passed."]},
    \\            {"title": "htop", "app": "ghostty", "content": []}
    \\          ]
    \\        }
    \\      }
    \\    },
    \\    {
    \\      "title": "Preferences — Files", "app": "nautilus", "x": 752, "y": 64, "w": 360, "h": 400,
    \\      "content": [
    \\        "[General] [Views] [Search]",
    \\        "",
    \\        "Sort folders before files   [On]",
    \\        "Show hidden files           [Off]",
    \\        "Double click to open        [On]",
    \\        "Expand folders in list      [Off]",
    \\        "",
    \\        "Icon size [Small] [Medium] [Large]",
    \\        "",
    \\        "                    [Cancel] [Apply] [OK]"
    \\      ]
    \\    },
    \\    {
    \\      "x": 24, "y": 492, "w": 700, "h": 190, "sandbox": {"name": "web", "color": "#7a3e9d"},
    \\      "tabs": [
    \\        {"title": "Calendar — Brave", "app": "brave", "content": ["[Today] [<] [>]   December 2026   [Day] [Week] [Month]"]},
    \\        {"title": "Maps — Brave", "app": "brave", "content": []}
    \\      ]
    \\    }
    \\  ],
    \\  "notifications": [
    \\    {
    \\      "app": "Firefox", "summary": "Download complete", "body": "kwm-playground.tar.gz (2.4 MB) is in ~/Downloads.",
    \\      "actions": ["Open", "Show in folder"], "icon": true, "timeout": 30000, "elapsed": 9000
    \\    }
    \\  ]
    \\}
;
