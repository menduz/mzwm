# The tabs of the host windows, in Rocq

A model of `src/lib/tabs.zig` (the rules of the tabs of a host window) and
of their application in `src/wm/host.zig`: which windows share a host
window, which tab is active after a new tab, a close, a drag along the tab
bar and a drop, that a window is in at most one host window, and that a
host window moved by the pointer floats, is tiled and merges with all its
tabs while a tab moved alone leaves it (FEATURES.md HW21, HW22). `PLAN.md`
has the findings and the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

`bind.py` reads three decisions of the code and writes `Shipped.v`: the
line of `host.find_for` (a new window joins only a host window with its
own tags, the repair of F01), `tabs.merged_active` (the active tab after a
merge, HW22) and the return of `drag.moves_host` (`src/lib/window/drag.zig`,
applied in `seat.zig`: a move by the pointer is of the host window when the
press was not on a tab and not on the title of a window in the bar; from
the bar only while it shows the tabs of the host window, HW21); any other
shape of the code stops the gate. A change of the anchored lines of
`tabs.zig`, `drag.zig`, `host.zig`, `window.zig`, `seat.zig` and
`context.zig` turns the gate red until `./gate drift` is read and
recorded.

| File | What |
|---|---|
| `Model.v` | the candidate rule, the index rules, the tabs, the host windows and the world; the merge of a host window, and the floating state of a host window under a move of the pointer |
| `Claims.v` | what holds: the active tab after a close, a new tab, a drop; one host window per window; the tabs, their order and the active tab after a merge; a host window tiled or floating with all its tabs after a drag or a drop |
| `Shipped.v` | generated: the policy of the code, `merged_active`, and the `whole_host` decision |
| `Findings.v` | F01 with the old policy, the repaired policy, and the edges, also of a merge and of a drag |

The Zig tests of `tabs.zig` and `tab_bar.zig` run in `zig build test`
(`nix build path:.`); the headless test `nix/test-tabs.sh` runs the host
windows in river.
