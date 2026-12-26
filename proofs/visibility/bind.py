#!/usr/bin/env python3
"""The two decisions of the code, as Shipped.v.

- tabs.hosted (src/lib/tabs.zig): does a sticky window stay out of a host
  window? The return line decides. The line has the windows of the host
  (HW1): a window in a sandbox or on the host.
- Window.swallow (src/wm/window.zig): does the swallowed window leave its
  host window? A body that names no host window does not.

Any other shape stops the gate: review Model.v against the code, then
update this script.
"""
import os
import re
import sys
from pathlib import Path

root = Path(os.environ["PROOF_ROOT_KWM"])

tabs = (root / "src/lib/tabs.zig").read_text()
body = re.search(r"pub fn hosted\(c: Candidate\) bool \{\n(.*?)\n\}\n", tabs, re.S)
if not body:
    sys.exit("tabs.zig: hosted not found: review Model.v against tabs.zig, then update bind.py")
returns = [line.strip() for line in body.group(1).splitlines() if line.strip().startswith("return")]
WITHOUT_STICKY = "return c.ssd and (c.sandbox or c.on_host) and !c.warning;"
WITH_STICKY = "return c.ssd and (c.sandbox or c.on_host) and !c.warning and !c.sticky;"
if returns == [WITHOUT_STICKY]:
    not_sticky = "false"
elif returns == [WITH_STICKY]:
    not_sticky = "true"
else:
    sys.exit(f"tabs.zig: hosted is outside the translated grammar ({returns}): review Model.v, then update bind.py")

window = (root / "src/wm/window.zig").read_text()
body = re.search(r"\nfn swallow\(self: \*Self, window: \*Self\) void \{\n(.*?)\n\}\n", window, re.S)
if not body:
    sys.exit("window.zig: swallow not found: review Model.v against window.zig, then update bind.py")
if "host" not in body.group(1):
    leaves = "false"
elif "window.leave_host()" in body.group(1):
    leaves = "true"
else:
    sys.exit("window.zig: swallow names a host window in a shape bind.py does not read: review Model.v, then update bind.py")

Path(os.environ["PROOF_BUILD"], "Shipped.v").write_text(
    "From Visibility Require Import Model.\n"
    f"Definition shipped := Policy {not_sticky} {leaves}.\n"
)
