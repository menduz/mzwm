# The queues of dunst, in Rocq

A model of the queues of dunst 1.13.2 (`src/queues.c`): the lists waiting,
displayed and history, and the events that change them (Notify,
CloseNotification, the update of `queues_update`, the pause level,
history-pop, the context menu, the reload). It is the reference of section 4
of `doc/dunst.md` (kwm keeps these queues with the constants of its section
1: limit 20, history 20, one pause for all) and checks the defects D-1 to D-7
of its section 16, so that the queue of kwm does not copy them. `PLAN.md` has the findings and the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

`gate` fetches the tag `v1.13.2` of dunst with Nix (the hash of our nixpkgs)
and links it to `_build/dunst-src`, the root `dunst` of `proof.json`.
`bind.py` reads the decisions of the code (the walk of the seep step, the
check of NotificationAction, the default of `always_run_script`, the steps of
`reload`, the lock of the menu, the replaces_id path, the order of
`sort = update`) and writes `Shipped.v`; any other shape of the code stops
the gate.

| File | What |
|---|---|
| `Model.v` | the state, the policy (the decisions of the code) and the step function |
| `Claims.v` | what holds for a policy: unique IDs, scripts once, one lock, the history bound, the limit and the pause after an update, the forward walk, the reload, the action position |
| `Order.v` | the comparison of `sort = update` |
| `Shipped.v` | generated: the policy of dunst |
| `Kwm.v` | generated: the policy of kwm |
| `Findings.v` | the traces of D-1 to D-7 with the shipped policy, the repaired policy, the edges, and that kwm has the repaired policy |

`bind_kwm.py` reads the same decisions in the notifications of kwm
(`src/kwm/notify_queue.zig`, `notify_bus.zig`, `notify_view.zig`, the root
`kwm`) and writes `Kwm.v`; the claim C17 shows that it is the repaired
policy, so the claims of the repairs hold for kwm too. A change of these
files of kwm turns the gate red until `./gate drift` is read and recorded.

`mutants --auto --module Findings` reports the times and values of the
traces: the traces break the claims with these other values too.
