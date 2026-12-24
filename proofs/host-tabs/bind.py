#!/usr/bin/env python3
"""The decision of host.find_for of kwm (src/kwm/host.zig), as Shipped.v.

The line of find_for that skips a host window decides if a new window joins
only a host window with its own tags (the repair of F01). Any other shape of
the line stops the gate: review Model.v against the code, then update this
script.
"""
import os
import re
import sys
from pathlib import Path

source = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/kwm/host.zig").read_text()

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

Path(os.environ["PROOF_BUILD"], "Shipped.v").write_text(
    "From HostTabs Require Import Model.\n"
    f"Definition shipped := Policy {value}.\n"
)
