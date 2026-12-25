# The panes of the host windows, in Rocq

A model of `src/lib/tabs/split_tree.zig` (the tree of panes of a host
window: a split of a pane, the removal of a pane, the places of the panes,
the direction and the part of a drop, the ratio of a band) and of its
application in `src/wm/host.zig` (the focused pane, the window of the host
window in the layout, the focus after a pane goes): FEATURES.md HW14,
HW15, HW17, HW18 and HW19. `PLAN.md` has the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

A change of the anchored lines of `split_tree.zig`, `host.zig` and
`context.zig` turns the gate red until `./gate drift` is read and recorded.

| File | What |
|---|---|
| `Model.v` | the tree, `split`, `remove`, `sibling`, the focus, `slots` with `first_size`, `drop_direction`, `drop_part`, `ratio_at` (per mille) |
| `Claims.v` | what holds: a split adds the pane next to the pane that splits and keeps the tabs; a removal takes only that pane, its sibling stays, the focus lands in the tree; the focus of a tab focuses its pane; the places partition the split; the ratio keeps the minimum; the drop goes to the nearest edge or the center |
| `Findings.v` | the edges, as the Zig tests of `split_tree.zig` |

The drawing of the rows and of the bands (`tab_row.zig`, `band_fills`,
`host_frame`, `band_place`, `row_inside`: HW15, HW16, HW20) has Zig tests
in `split_tree.zig` and `tab_row.zig`, and the headless test
`nix/test-panes.sh` runs the panes in river.
