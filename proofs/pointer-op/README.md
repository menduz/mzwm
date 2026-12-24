# The pointer operation of a seat, in Rocq

A model of the interactive pointer operation of kwm (`seat.zig`: `op_start`,
`op_end`, the events `op_delta` and `op_release` of river; `window.zig`: the
close of a window): which window an event of the operation acts on, and
when the operation ends. River runs an operation until `op_end` in a manage
sequence, also after the window closes. FEATURES.md DR7 decides: the seat
owns the operation and its window (as the seat operation of sway, the
grabbed view of labwc and the cursor mode of river), and the close of that
window cancels it. `bind.py` reads the values of the code (`Shipped.v`);
F01 is the crash of 2026-12-24 (`reached unreachable code` in
`rwm_seat_listener`). `PLAN.md` has the findings and the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

| File | What |
|---|---|
| `Model.v` | the state (river, the seat, the windows, the focus), the events start, delta, release, close, refocus, manage, the invariant |
| `Claims.v` | what holds with the repaired policy: no event without an operation, the invariant through every event, the cancel on close, the end |
| `Shipped.v` | generated: the policy of the code |
| `Findings.v` | F01 and F02 with the policy of the code, and the repaired traces |
