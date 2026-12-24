# The visibility of a window, in Rocq

A model of `is_visible_in` and `shows_in_host` of `src/kwm/window.zig` with
the rules that put a window in a host window (`tabs.hosted`) and the two
rules of FEATURES.md HW1 and HW11 that the Zig does not have yet: a sticky
window is never in a host window, and a swallowed window leaves its host
window (the swallower takes its tab, in its place; the end of the swallow
puts it back after the swallower). The policy of the model holds the two
decisions; `bind.py` reads the values of the code (`Shipped.v`), and the
findings F01 and F02 are the counterexamples under them. `PLAN.md` has the
findings and the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

| File | What |
|---|---|
| `Model.v` | the attributes of a window, the host windows, the visibility, the swallow, the sticky state, the invariant |
| `Claims.v` | what holds with the repaired policy: the active tab shows, a sticky window shows everywhere, the swallower takes the tab, the invariant holds |
| `Shipped.v` | generated: the policy of the code |
| `Findings.v` | F01 and F02 with the policy of the code, and the repaired runs |
