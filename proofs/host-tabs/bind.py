#!/usr/bin/env python3
"""The decisions of kwm that the model takes from the code, as Shipped.v.

The line of host.find_for (src/wm/host.zig) that skips a host window decides
if a new window joins only a host window with its own tags (the repair of
F01); tabs.merged_active (src/lib/tabs.zig) gives the active tab after a
merge (HW22); the line of seat.zig that sets whole_host decides when a move
by the pointer is of the host window (HW21). Any other shape of these lines
stops the gate: review Model.v against the code, then update this script.
The decisions of kwm that the model takes from the code, as Shipped.v.

The line of host.find_for (src/wm/host.zig) that skips a host window decides
if a new window joins only a host window with its own tags (the repair of
F01); tabs.merged_active (src/lib/tabs.zig) gives the active tab after a
merge (HW22); the line of seat.zig that sets whole_host decides when a move
by the pointer is of the host window (HW21). Any other shape of these lines
stops the gate: review Model.v against the code, then update this script.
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

# seat.zig: the move is of the host window (HW21). The line reads
# `const whole_host = <atoms joined by and, or by or>;` with the atoms
# `op_data.tab` and `op_data.from_bar`, negated or not.
seat_source = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/wm/seat.zig").read_text()
lines = re.findall(r"^\s*const whole_host = (.*);$", seat_source, re.M)
ATOMS = {"op_data.tab": "tab", "!op_data.tab": "negb tab", "op_data.from_bar": "from_bar", "!op_data.from_bar": "negb from_bar"}
if len(lines) != 1:
    sys.exit(f"seat.zig: whole_host is outside the translated grammar ({lines}): review Model.v, then update bind.py")
expr = lines[0]
if " and " in expr and " or " in expr:
    sys.exit(f"seat.zig: whole_host mixes and and or ({expr}): review Model.v, then update bind.py")
op = " && " if " and " in expr else " || "
atoms = expr.split(" and " if " and " in expr else " or ")
if not set(atoms) <= set(ATOMS):
    sys.exit(f"seat.zig: whole_host is outside the translated grammar ({expr}): review Model.v, then update bind.py")
whole_host = op.join(ATOMS[a] for a in atoms)

Path(os.environ["PROOF_BUILD"], "Shipped.v").write_text(
    "From HostTabs Require Import Model.\n"
    f"Definition shipped := Policy {value}.\n"
    f"Definition shipped_merged_active (at_ a : nat) : nat := {merged_active}.\n"
    f"Definition shipped_whole_host (tab from_bar : bool) : bool := {whole_host}.\n"
)
