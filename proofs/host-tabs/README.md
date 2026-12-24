# The tabs of the host windows, in Rocq

A model of `src/kwm/tabs.zig` (the rules of the tabs of a host window) and
of their application in `src/kwm/host.zig`: which windows share a host
window, which tab is active after a new tab, a close, a drag along the tab
bar and a drop, and that a window is in at most one host window. `PLAN.md`
has the findings and the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

`bind.py` reads the decision of `host.find_for` (a new window joins only a
host window with its own tags, the repair of F01) and writes `Shipped.v`;
any other shape of the code stops the gate. A change of the anchored lines
of `tabs.zig`, `host.zig` and `window.zig` turns the gate red until
`./gate drift` is read and recorded.

| File | What |
|---|---|
| `Model.v` | the candidate rule, the index rules, the tabs, the host windows and the world |
| `Claims.v` | what holds: the active tab after a close, a new tab, a drop; one host window per window |
| `Shipped.v` | generated: the policy of the code |
| `Findings.v` | F01 with the old policy, the repaired policy, and the edges |

The Zig tests of `tabs.zig` and `tab_bar.zig` run in `zig build test`
(`nix build path:.`); the headless test `nix/test-tabs.sh` runs the host
windows in river.
