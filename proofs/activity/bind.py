#!/usr/bin/env python3
"""The decisions of kwm that the model takes from src/lib/activity.zig, as
Shipped.v: the body of on_activation (AC3, AC4), the return of busy (AC6),
and three lines of step (AC7): the guard of the attention and of the
notification, the end of the activity at the focus, and the guard of the end
of the busy state. Any other shape of these lines stops the gate: review
Model.v against the code, then update this script.
"""
import os
import re
import sys
from pathlib import Path

source = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/lib/activity.zig").read_text()


def body_of(signature):
    m = re.search(re.escape(signature) + r" \{\n(.*?)\n\}\n", source, re.S)
    if not m:
        sys.exit(f"activity.zig: {signature} not found: review Model.v, then update bind.py")
    return [line.strip() for line in m.group(1).splitlines() if line.strip()]


REQUESTS = {"present", "attention", "none"}
lines = body_of("pub fn on_activation(own: bool, focused: bool) Request")
m = [re.fullmatch(p, l) for p, l in zip([r"if \(own\) return \.(\w+);", r"if \(focused\) return \.(\w+);", r"return \.(\w+);"], lines)]
if len(lines) != 3 or not all(m) or not {x.group(1) for x in m} <= REQUESTS:
    sys.exit(f"activity.zig: on_activation is outside the translated grammar ({lines}): review Model.v, then update bind.py")
on_activation = f"if own then {m[0].group(1)} else if focused then {m[1].group(1)} else {m[2].group(1)}"

lines = body_of("pub fn busy(s: State) bool")
if len(lines) != 1 or not lines[0].startswith("return ") or not lines[0].endswith(";"):
    sys.exit(f"activity.zig: busy is outside the translated grammar ({lines}): review Model.v, then update bind.py")
ATOMS = {"s.idle": "idle s", "s.locks > 0": "(0 <? locks s)"}
terms = []
for token in re.findall(r"s\.locks > 0|s\.idle|\band\b|\bor\b|\S", lines[0][len("return "):-1]):
    if token in ATOMS:
        terms.append(ATOMS[token])
    elif token in ("and", "or"):
        terms.append({"and": "&&", "or": "||"}[token])
    elif token in ("(", ")"):
        terms.append(token)
    else:
        sys.exit(f"activity.zig: busy is outside the translated grammar ({lines[0]}): review Model.v, then update bind.py")
busy = " ".join(terms)

step = body_of("pub fn step(s: State, event: Event, focused: bool) State")
def choose(name, shapes):
    found = [value for line, value in shapes.items() if line in step]
    if len(found) != 1:
        sys.exit(f"activity.zig: step ({name}) is outside the translated grammar: review Model.v, then update bind.py")
    return found[0]
attention = choose("attention", {".attention, .notification => if (!focused) {": "true", ".attention, .notification => if (true) {": "false"})
focus = choose("focus", {".focus => n.activity = false,": "true", ".focus => {},": "false"})
busy_end = choose("busy end", {"if (busy(s) and !busy(n) and !focused) n.activity = true;": "true", "if (busy(s) and !busy(n)) n.activity = true;": "false"})

Path(os.environ["PROOF_BUILD"], "Shipped.v").write_text(
    "From Stdlib Require Import Arith.PeanoNat Bool.\n"
    "From Activity Require Import Model.\n"
    f"Definition shipped_on_activation (own focused : bool) : request := {on_activation}.\n"
    f"Definition shipped_busy (s : state) : bool := {busy}.\n"
    f"Definition shipped := Policy {attention} {focus} {busy_end}.\n"
    "Definition shipped_step := step shipped shipped_busy.\n"
)
