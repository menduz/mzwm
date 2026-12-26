# The activity of the windows, in Rocq

A model of the decisions of `src/lib/activity.zig` (FEATURES.md AC3, AC4,
AC6, AC7): a request to activate a window with a token of kwm presents the
window, another one makes a window without the focus want attention; a
window is busy while it holds an idle inhibitor or a lock of the Inhibit
portal; a window without the focus gets activity from an attention, a
notification or the end of its busy state, and the focus ends it.
`bind.py` reads the decisions of the code (`Shipped.v`). `PLAN.md` has the
claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

| File | What |
|---|---|
| `Model.v` | the state of a window, the events, `step` with the decisions as a policy |
| `Claims.v` | the claims on the decisions of the code |
| `Findings.v` | the edges: a task in a terminal, an inhibitor and a lock, the four requests |
| `bind.py` | `Shipped.v` from `activity.zig` |
