#!/usr/bin/env python3
"""The decisions of kwm that the model takes from the code, as Shipped.v.

The line of host.find_for (src/wm/host.zig) that skips a host window decides
if a new window joins only a host window with its own tags (the repair of
F01); tabs.merged_active (src/lib/tabs.zig) gives the active tab after a
merge (HW22); the return of drag.moves_host (src/lib/window/drag.zig, applied
in seat.zig) decides when a move by the pointer is of the host window
(HW21). Any other shape of these lines stops the gate: review Model.v
against the code, then update this script.
tabs.maximize_moves (src/lib/tabs.zig, applied in host.zig) gives the
maximized state of the windows of a host window when the window that shows
changes (HW20).
The line of Window.set_tag (src/wm/window.zig) that acts on the host window
decides if a change of the tags of a tab moves its host window with all
its tabs (HW23), or makes the tab leave and join on the new tags (the code
before HW23).
"""
import os
import re
import sys
from pathlib import Path

source = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/wm/host.zig").read_text()

body = re.search(r"pub fn find_for\(window: \*Window, key: \[\]const u8\) \?\*Self \{\n(.*?)\n\}\n", source, re.S)
if not body:
    sys.exit("host.zig: find_for not found: review Model.v against host.zig, then update bind.py")
skips = [line.strip() for line in body.group(1).splitlines() if line.strip().startswith("if (w.output")]
WITH_TAGS = "if (w.output != output or w.tag != window.tag or w.floating != window.floating or !w.is_visible_in(output)) continue;"
WITHOUT_TAGS = "if (w.output != output or w.floating != window.floating or !w.is_visible_in(output)) continue;"
if skips == [WITH_TAGS]:
    value = "true"
elif skips == [WITHOUT_TAGS]:
    value = "false"
else:
    sys.exit(f"host.zig: find_for is outside the translated grammar ({skips}): review Model.v, then update bind.py")

# tabs.merged_active (src/lib/tabs.zig): the active tab after a merge (HW22).
tabs_source = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/lib/tabs.zig").read_text()
body = re.search(r"pub fn merged_active\(at: usize, active: usize, len: usize\) usize \{\n(.*?)\n\}\n", tabs_source, re.S)
if not body:
    sys.exit("tabs.zig: merged_active not found: review Model.v against tabs.zig, then update bind.py")
returns = re.findall(r"^\s*return (.*);$", body.group(1), re.M)
TERMS = {"at": "at_", "active": "a"}
if len(returns) != 1 or not re.fullmatch(r"[a-z]+( \+ [a-z]+)*", returns[0]) or not set(returns[0].split(" + ")) <= set(TERMS):
    sys.exit(f"tabs.zig: merged_active is outside the translated grammar ({returns}): review Model.v, then update bind.py")
merged_active = " + ".join(TERMS[t] for t in returns[0].split(" + "))

# drag.moves_host (src/lib/window/drag.zig): the move is of the host window
# (HW21). The body is one `return <expr>;` with the atoms `grip.tab`,
# `grip.bar` and `grip.bar_tabs`, `!`, `and`, `or` and parentheses; `and`
# binds tighter than `or` in Zig as `&&` does in Rocq.
drag_source = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/lib/window/drag.zig").read_text()
body = re.search(r"pub fn moves_host\(grip: Grip\) bool \{\n(.*?)\n\}\n", drag_source, re.S)
if not body:
    sys.exit("drag.zig: moves_host not found: review Model.v against drag.zig, then update bind.py")
returns = re.findall(r"^\s*return (.*);$", body.group(1), re.M)
if len(returns) != 1 or len(body.group(1).strip().splitlines()) != 1:
    sys.exit(f"drag.zig: moves_host is outside the translated grammar ({body.group(1)!r}): review Model.v, then update bind.py")
GRIP = {"grip.tab": "tab", "grip.bar": "bar", "grip.bar_tabs": "bar_tabs"}
terms = []
for token in re.findall(r"grip\.[a-z_]+|\band\b|\bor\b|\S", returns[0]):
    if token in GRIP:
        terms.append(GRIP[token])
    elif token == "!":
        terms.append("negb")
    elif token == "and":
        terms.append("&&")
    elif token == "or":
        terms.append("||")
    elif token in ("(", ")"):
        terms.append(token)
    else:
        sys.exit(f"drag.zig: moves_host is outside the translated grammar ({returns[0]}): review Model.v, then update bind.py")
whole_host = " ".join(terms)

window = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/wm/window.zig").read_text()
set_tag = re.search(r"pub fn set_tag\(self: \*Self, tag: u32\) void \{\n(.*?)\n\}\n", window, re.S)
if not set_tag:
    sys.exit("window.zig: set_tag not found: review Model.v against window.zig, then update bind.py")
lines = [line.strip() for line in set_tag.group(1).splitlines()]
MOVES_HOST = "if (self.host) |host| return host.set_tag(tag);"
LEAVES_HOST = "if (changed) self.leave_host();"
if MOVES_HOST in lines:
    retag = "true"
elif LEAVES_HOST in lines:
    retag = "false"
else:
    sys.exit("window.zig: set_tag is outside the translated grammar: review Model.v, then update bind.py")

# tabs.maximize_moves (src/lib/tabs.zig, applied in host.zig): the
# maximized state of the window that shows and of the window that hides or
# leaves, from the state of the second one (HW20). The body is one
# `return .{ .shown = V, .previous = V };` with V `previous`, `true` or
# `false`.
body = re.search(r"pub fn maximize_moves\(previous: bool\) Maximized \{\n(.*?)\n\}\n", tabs_source, re.S)
if not body:
    sys.exit("tabs.zig: maximize_moves not found: review Model.v against tabs.zig, then update bind.py")
moves = re.fullmatch(r"\s*return \.\{ \.shown = (previous|true|false), \.previous = (previous|true|false) \};", body.group(1))
if not moves:
    sys.exit(f"tabs.zig: maximize_moves is outside the translated grammar ({body.group(1)!r}): review Model.v, then update bind.py")
VALUE = {"previous": "p", "true": "true", "false": "false"}
maximize_moves = f"({VALUE[moves.group(1)]}, {VALUE[moves.group(2)]})"

Path(os.environ["PROOF_BUILD"], "Shipped.v").write_text(
    "From HostTabs Require Import Model.\n"
    f"Definition shipped := Policy {value} {retag}.\n"
    f"Definition shipped_merged_active (at_ a : nat) : nat := {merged_active}.\n"
    f"Definition shipped_whole_host (tab bar bar_tabs : bool) : bool := {whole_host}.\n"
    f"Definition shipped_maximize_moves (p : bool) : bool * bool := {maximize_moves}.\n"
)
