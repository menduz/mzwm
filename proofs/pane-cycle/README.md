# The focus through the panes, in Rocq

A model of `focus_iter` with `panes = true` (FEATURES.md HW25):
`pane_step` and `pane_entry` of `src/lib/tabs/split_tree.zig`, their
application in `src/wm/host.zig`, and `focus_iter` of
`src/wm/context.zig`. The windows that show are a list of the counts of
their panes, in the order of the layout; `PLAN.md` has the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

| File | What |
|---|---|
| `Model.v` | `pane_step`, `pane_entry`, the next window of FO2 around the end, `cycle` (one step of focus_iter with panes), the rank of a place in the cycle |
| `Claims.v` | what holds: a step stays on a pane of a window that shows; the panes come first; past the last pane the next window, at its first pane forward and its last pane backward; a step forward then backward comes back; a step forward goes to the next rank of one cycle of all panes |
| `Findings.v` | the edges, as the Zig test of `split_tree.zig` |

How FO2 finds the windows (the tags, the output, `skip`) and the scroller
without wrap are not in the model (`proof.json`, "uncovered");
`nix/test-panes.sh` presses Alt+Tab and Alt+Shift+Tab in river.
