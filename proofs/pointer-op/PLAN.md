# PointerOp: what is proven and what to fix

The interactive pointer operation of a seat of kwm (seat.zig: op_start, op_end, the events op_delta and op_release; window.zig: the close of a window): which window an event of the operation acts on, when the operation ends, and that the close of its window cancels it (FEATURES.md DR7). The geometry of a move or a resize, the drop of a window and the key bindings are left out.

18 claims proven, 0 findings open, 2 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | With the repaired policy and the invariant, op_delta acts on the window of the operation or changes nothing: it never finds a window without an operation (DR7). | `Claims.delta_safe` | `src/kwm/seat.zig:1093` |
| C02 | At the start, no window owns an operation: the invariant holds (DR7). | `Claims.start_state_inv` | `src/kwm/seat.zig:233` |
| C03 | The start of an operation gives the window the operation and the ownership together: the invariant holds (DR7). | `Claims.start_inv` | `src/kwm/seat.zig:233`, `src/kwm/window.zig:1950` |
| C04 | With the repaired policy, the release queues the .stop of the window of the operation and keeps the invariant (DR7). | `Claims.release_inv` | `src/kwm/seat.zig:1211` |
| C05 | With the repaired policy, the close of any window keeps the invariant: the owner goes with its operation (DR7). | `Claims.close_inv` | `src/kwm/window.zig:290` |
| C06 | A change of the focus keeps the invariant (DR7). | `Claims.refocus_inv` | `src/kwm/seat.zig:1093` |
| C07 | The manage sequence that ends an operation keeps the invariant (DR7). | `Claims.manage_inv` | `src/kwm/seat.zig:254`, `src/kwm/seat.zig:278` |
| C08 | With the repaired policy, the close of the window of the operation cancels it: no window owns it, and the next manage sequence ends it with river (DR7). | `Claims.close_cancels` | `src/kwm/window.zig:290`, `src/kwm/seat.zig:278`, `src/kwm/seat.zig:271` |
| C09 | A change of the focus during the operation does not change its window (DR7). | `Claims.refocus_keeps_owner` | `src/kwm/seat.zig:1093` |
| C10 | A second operation does not start while one runs (DR7). | `Claims.start_busy` | `src/kwm/seat.zig:233` |
| C11 | With the repaired policy, the release and the next manage sequence end the operation: river stops it, no window owns it, and the window has no operation (DR7). | `Claims.release_ends` | `src/kwm/seat.zig:1211`, `src/kwm/seat.zig:254` |
| C12 | The code acts on the window of the operation of the seat in op_delta and op_release, and the close of a window cancels its operation: the repaired policy (F01, F02, DR7). | `Findings.shipped_policy` | `src/kwm/seat.zig:1093`, `src/kwm/seat.zig:271`, `src/kwm/window.zig:290` |
| C13 | F01: with the policy of the code, a press on the tab of a window, the close of that window and a pointer motion give op_delta to a window without an operation: the panic (DR7, HW9). | `Findings.crash_after_close` | `src/kwm/seat.zig:1093`, `src/kwm/window.zig:290` |
| C14 | With the repaired policy, the same trace changes nothing at the motion, no window owns the operation, and the next manage sequence ends it (DR7). | `Findings.repaired_after_close` | `src/kwm/seat.zig:1093`, `src/kwm/window.zig:290` |
| C15 | F02: with the policy of the code, a change of the focus during the operation and a pointer motion give op_delta to a window without an operation: the panic (DR7). | `Findings.crash_after_refocus` | `src/kwm/seat.zig:1093` |
| C16 | With the repaired policy, a change of the focus during the operation leaves the next op_delta on the window of the operation (DR7). | `Findings.repaired_after_refocus` | `src/kwm/seat.zig:1093` |
| C17 | F02: with the policy of the code, a release while another window has the focus gives no .stop, and river keeps the operation after the manage sequence (DR7). | `Findings.release_misses` | `src/kwm/seat.zig:1211` |
| C18 | With the repaired policy, after the release and the manage sequence no operation runs, and a new one can start (DR7). | `Findings.release_then_start` | `src/kwm/seat.zig:233`, `src/kwm/seat.zig:254`, `src/kwm/seat.zig:1211` |

## Repaired

| Finding | What was wrong | Test | Claim |
| --- | --- | --- | --- |
| F01 | The close of the window of a pointer operation leaves the operation to the focused window: a panic | `nix/test-tabs.sh, the step 'the pointer operation of a tab': a press on the tab of a fullscreen window shows it and starts no operation; its close during the press and a motion leave kwm running (no panic in the log). Before the repair this step crashed kwm. The Zig tests of pointer_op.zig cover the state.` | C01 |
| F02 | A change of the focus during a pointer operation moves the operation to the focused window | `The model (Findings.repaired_after_refocus); the Zig tests of pointer_op.zig; a headless test needs a focus change during a drag, which the tests do not drive yet.` | C09 |

## Not covered

- The geometry of a move or a resize (drag.zig, border_resize.zig) and the drop of a window (the drop targets): the model has only the owner of the operation.
- The start of an operation from a key binding (pointer_move, pointer_resize) is the same start as a press on a decoration: the model does not tell them apart.
- The .stop of the window and op_end in the same manage sequence: the model ends the operation in one step.
- A press that does not start an operation (a press on the tab of a fullscreen window shows it: HW9): the model has no fullscreen state.
