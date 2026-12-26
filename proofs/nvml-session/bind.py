#!/usr/bin/env python3
"""The five decisions of src/lib/widgets/nvml.zig, as Shipped.v.

- tick: the first test is `!enabled or !awake` (guard_awake), and a reading
  that runs stops a second one (one_at_a_time).
- read: dlopen only while the library is untried (load_once), and
  `defer driver.shutdown();` right after nvmlInit (close_each_read).
- done: the cause of the last log is not logged again (log_once).

Each decision is one line of a known shape. Any other shape stops the gate:
review Model.v against the code, then update this script.
"""
import os
import re
import sys
from pathlib import Path

src = (Path(os.environ["PROOF_ROOT_KWM"]) / "src/lib/widgets/nvml.zig").read_text()


def body(name):
    m = re.search(r"\npub fn " + name + r"\(.*?\) .*? \{\n(.*?)\n\}\n", src, re.S)
    if not m:
        sys.exit(f"nvml.zig: fn {name} not found: review Model.v, then update bind.py")
    return [line.strip() for line in m.group(1).splitlines() if line.strip()]


def decide(lines, fn, yes, no):
    if yes in lines:
        return "true"
    if no is not None and no in lines:
        return "false"
    if no is None:
        return "false"
    sys.exit(f"nvml.zig: {fn} has neither {yes!r} nor {no!r}: review Model.v, then update bind.py")


tick = body("tick")
guard = decide(tick[:1], "tick", "if (!enabled or !awake) {", "if (!enabled) {")
one = decide(tick, "tick", "if (s.busy) return false;", None)

read = body("read")
load = decide(read[:1], "read",
              "if (library.* == .untried) library.* = if (driver.load()) .loaded else .missing;",
              "library.* = if (driver.load()) .loaded else .missing;")
init = "if (!driver.init()) return .{ .failed = .no_driver };"
if init not in read:
    sys.exit("nvml.zig: read has no nvmlInit line of a known shape: review Model.v, then update bind.py")
after = read[read.index(init) + 1]
close = "true" if after == "defer driver.shutdown();" else "false"
if close == "false" and "driver.shutdown();" in " ".join(read):
    sys.exit("nvml.zig: read calls shutdown in a shape bind.py does not read: review Model.v, then update bind.py")

done = body("done")
once = decide(done, "done", "if (s.logged == cause) return null;", None)

Path(os.environ["PROOF_BUILD"], "Shipped.v").write_text(
    "From NvmlSession Require Import Model.\n"
    f"Definition shipped := Policy {guard} {one} {load} {close} {once}.\n"
)
