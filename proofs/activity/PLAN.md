# Activity: what is proven and what to fix

The activity of a window of kwm (src/lib/activity.zig, applied in context.zig and window.zig): the decision of a request to activate a window (a token of kwm presents it, another one makes a window without the focus want attention, AC3, AC4), the busy state of a window (an idle inhibitor or a lock of the Inhibit portal, AC6), and its activity (an attention, a notification or the end of the busy state without the focus give it, the focus ends it, AC7).

12 claims proven, 0 findings open, 0 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | A request to activate a window with a token of kwm presents the window (AC3). | `Claims.own_token_presents` | `src/lib/activity.zig:91`, `src/wm/activity.zig:186` |
| C02 | A request with another token makes a window without the focus want attention, and does nothing to the window with the focus (AC4). | `Claims.other_token_attention` | `src/lib/activity.zig:91`, `src/wm/activity.zig:186` |
| C03 | A window is busy exactly while it holds an idle inhibitor or a lock of the Inhibit portal (AC6). | `Claims.busy_iff` | `src/lib/activity.zig:110`, `src/lib/activity.zig:99` |
| C04 | The focus ends the activity of a window (AC7). | `Claims.focus_ends_activity` | `src/lib/activity.zig:132`, `src/wm/context.zig:667`, `src/wm/activity.zig:54` |
| C05 | A window with the focus never gets activity, whatever the event (AC7). | `Claims.focused_no_activity` | `src/lib/activity.zig:132`, `src/wm/context.zig:667`, `src/wm/activity.zig:54` |
| C06 | Without the focus, an attention request or a notification gives a window activity (AC7). | `Claims.unfocused_attention` | `src/lib/activity.zig:132`, `src/wm/activity.zig:54` |
| C07 | Without the focus, the end of the busy state gives a window activity (AC7). | `Claims.busy_end_activity` | `src/lib/activity.zig:110`, `src/lib/activity.zig:132`, `src/wm/activity.zig:54` |
| C08 | An attention, a notification and the focus do not change the busy state (AC6). | `Claims.other_events_keep_busy` | `src/lib/activity.zig:110`, `src/lib/activity.zig:132` |
| C09 | Locks that start and then end, as many of each, leave the busy state of the idle inhibitors alone (AC6). | `Claims.locks_balance` | `src/lib/activity.zig:110`, `src/lib/activity.zig:132` |
| C10 | A task in a terminal without the focus: busy without activity while the lock holds, activity when it ends, none after the focus; with the focus, no activity (AC6, AC7). | `Findings.task_edges` | `src/lib/activity.zig:110`, `src/lib/activity.zig:132` |
| C11 | An idle inhibitor and a lock: busy until both end, then activity; the end of a lock that did not start keeps the count at 0 (AC6, AC7). | `Findings.busy_edges` | `src/lib/activity.zig:110`, `src/lib/activity.zig:132` |
| C12 | The four requests: a token of kwm presents a window with or without the focus; another token marks only a window without the focus (AC3, AC4). | `Findings.request_edges` | `src/lib/activity.zig:91`, `src/wm/activity.zig:186` |

## Not covered

- The tokens of kwm (Tokens.add, Tokens.take: once, 30 s) and the matching of a notification with its windows (rank) have Zig tests in activity.zig, not claims.
- The count of the locks is a u32 that saturates in the code and a nat in the model.
- The Wayland side: river_window_activity_v1, the requests of the Inhibit portal on the bus, the drawing of the spinner and of the blink (Zig tests, the playground, nix/test-activity.sh).
