#!/usr/bin/env python3
"""The two decisions of the code, as Shipped.v.

- seat.zig, the handler of op_delta: which window the event acts on. The
  first `const window = ...` line of the handler decides: the focused
  window of before the repair, or the window of the operation of the seat.
- window.zig, destroy: does the close of a window cancel its operation
  (`seat.op_cancel(self)`)?

Any other shape stops the gate: review Model.v against the code, then
update this script.
"""
import os
import re
import sys
from pathlib import Path

root = Path(os.environ["PROOF_ROOT_KWM"])

seat = (root / "src/kwm/seat.zig").read_text()
at = seat.find(".op_delta => |data| {")
if at < 0:
    sys.exit("seat.zig: the handler of op_delta not found: review Model.v, then update bind.py")
line = re.search(r"\n\s*const window = (.*)\n", seat[at:])
if not line:
    sys.exit("seat.zig: op_delta has no `const window = ...`: review Model.v, then update bind.py")
BY_FOCUS = "ctx.focused_window().?;"
BY_SEAT = "seat.op.window orelse {"
if line.group(1) == BY_FOCUS:
    by_seat = "false"
elif line.group(1) == BY_SEAT:
    by_seat = "true"
else:
    sys.exit(f"seat.zig: op_delta takes its window in a shape bind.py does not read ({line.group(1)!r}): review Model.v, then update bind.py")

window = (root / "src/kwm/window.zig").read_text()
body = re.search(r"\npub fn destroy\(self: \*Self\) void \{\n(.*?)\n\}\n", window, re.S)
if not body:
    sys.exit("window.zig: destroy not found: review Model.v, then update bind.py")
if "op_cancel" not in body.group(1):
    cancel = "false"
elif "seat.op_cancel(self);" in body.group(1):
    cancel = "true"
else:
    sys.exit("window.zig: destroy names op_cancel in a shape bind.py does not read: review Model.v, then update bind.py")

Path(os.environ["PROOF_BUILD"], "Shipped.v").write_text(
    "From PointerOp Require Import Model.\n"
    f"Definition shipped := Policy {by_seat} {cancel}.\n"
)
