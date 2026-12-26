# Visibility: what is proven and what to fix

The visibility of a window of kwm (is_visible_in and shows_in_host of src/wm/window.zig) with the rules that put a window in a host window (tabs.hosted: a window of a sandbox, or a window of the host, HW1) and the two rules of FEATURES.md HW1 and HW11 that the code does not have yet: a sticky window is never in a host window, and a swallowed window leaves its host window (the swallower takes its tab, in its place; the end of the swallow puts it back after the swallower). The join of a new window (proofs/host-tabs), the order of the focus stack, the outputs, the floating state and the geometry are left out.

20 claims proven, 2 findings open, 0 repaired, 0 accepted.

## To fix (2 open)

### F02 · P1 · A swallowed terminal stays a tab of its host window, and its tab shows nothing

- Trigger: A terminal (is_terminal) is a tab of a host window; a program started from it opens a window that swallows it (auto_swallow or toggle_swallow); the user presses the tab of the terminal.
- Consequence: The terminal is the active tab and hidden by the swallow, and the swallower is a hidden tab: the host window shows no window in its place, and its title bar belongs to a hidden window. FEATURES.md HW11 decides: the swallower takes the tab of the terminal, and the terminal is in no host window while swallowed.
- Evidence: model (`Findings.swallowed_tab_hides_host`), code `src/wm/window.zig:1936`, `src/wm/window.zig:1952`, `src/wm/window.zig:2687`, `src/wm/window.zig:2731`, `src/wm/window.zig:2007`
- Repair: swallow: the swallower takes the tab of the terminal, in its place, as the active tab (a replace in host.zig), and the terminal leaves the host window (window.leave_host); unswallow puts the terminal back as a tab after the swallower.
- Test that must fail first: nix/test-tabs.sh: a terminal tab swallowed by a window gives a host window with one tab, the swallower; after the close of the swallower, the terminal is the tab again (to write).
- Then holds: C04 `Claims.swallow_replaces`, With the repaired policy, the swallower takes the tab of the terminal, at its index, as the active tab, and the terminal is no tab of that host window (HW11).

### F01 · P2 · A sticky tab of a host window hides on the other tags

- Trigger: A window of a sandbox is a tab of a host window and becomes sticky (toggle_sticky, or the rule sticky) while another tab is active; the output changes to tags that are not the tags of the host window.
- Consequence: The window does not show (is_visible_in: not the active tab), although TG10 says that a sticky window shows on all tags of its output. FEATURES.md HW1 and HW11 decide: a sticky window is never in a host window.
- Evidence: model (`Findings.sticky_tab_hidden`), code `src/lib/tabs.zig:60`, `src/lib/tabs.zig:38`, `src/wm/window.zig:1936`, `src/wm/window.zig:1952`, `src/wm/window.zig:1973`, `src/wm/window.zig:1793`
- Repair: Candidate gets sticky (host_candidate reads window.sticky), tabs.hosted refuses a sticky window, and toggle_sticky and the rule call update_host: a window that becomes sticky leaves its host window (it gets the title bar of a plain window), and a window that stops being sticky gets a host window of its own.
- Test that must fail first: nix/test-tabs.sh: a tab that becomes sticky shows on another tag with the title bar of a plain window, and the host window keeps its other tab (to write).
- Then holds: C03 `Claims.sticky_shows_everywhere`, When no host window has a swallowed or a sticky tab, a sticky window that is not swallowed is visible on every tag (TG10, HW1).

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | With the repaired policy, a window is in a host window exactly when it has server side decorations, is in a sandbox or on the host, has no warning and is not sticky (HW1). | `Claims.hosted_iff` | `src/lib/tabs.zig:60`, `src/lib/tabs.zig:38`, `src/wm/window.zig:1973` |
| C02 | When the tabs of the host windows are not swallowed, not sticky, distinct and have the tags of their host window, the active tab of a host window on the current tags is visible (HW2, HW11). | `Claims.active_tab_visible` | `src/wm/window.zig:1936`, `src/wm/window.zig:1952` |
| C03 | When no host window has a swallowed or a sticky tab, a sticky window that is not swallowed is visible on every tag (TG10, HW1). | `Claims.sticky_shows_everywhere` | `src/wm/window.zig:1936`, `src/wm/window.zig:1793` |
| C04 | With the repaired policy, the swallower takes the tab of the terminal, at its index, as the active tab, and the terminal is no tab of that host window (HW11). | `Claims.swallow_replaces` | `src/wm/window.zig:2687`, `src/wm/window.zig:2007` |
| C05 | The repaired swallow of a new window keeps every tab not swallowed, not sticky and with the tags of its host window (HW11). | `Claims.swallow_keeps_inv` | `src/wm/window.zig:2687` |
| C06 | The repaired end of a swallow puts the terminal back as a tab with the tags of the swallower, and every tab stays not swallowed, not sticky and with the tags of its host window (WS11, HW11). | `Claims.unswallow_keeps_inv` | `src/wm/window.zig:2731` |
| C07 | With the repaired policy, a window that becomes sticky leaves its host window, and every tab stays not swallowed, not sticky and with the tags of its host window (HW11). | `Claims.make_sticky_keeps_inv` | `src/wm/window.zig:1793`, `src/wm/window.zig:2007` |
| C08 | With the repaired policy, a window that stops being sticky gets a host window of its own with its tags, and every tab stays not swallowed, not sticky and with the tags of its host window (HW11). | `Claims.unmake_sticky_keeps_inv` | `src/wm/window.zig:1793`, `src/wm/window.zig:2007` |
| C09 | A press on a tab changes only the active tab of its host window (HW4). | `Claims.activate_keeps_inv` | `src/wm/window.zig:1952` |
| C10 | The code ignores the sticky state in tabs.hosted, and its swallow leaves the host window alone (F01, F02). | `Findings.shipped_policy` | `src/lib/tabs.zig:60`, `src/wm/window.zig:2687` |
| C11 | F01: with the policy of the code, a sticky tab that is not the active tab is in a host window and is not visible on another tag (TG10 against HW2). | `Findings.sticky_tab_hidden` | `src/lib/tabs.zig:60`, `src/wm/window.zig:1936`, `src/wm/window.zig:1952` |
| C12 | F02: with the policy of the code, after a swallow and a press on the tab of the terminal, no tab of the host window is visible (WS10 against HW1). | `Findings.swallowed_tab_hides_host` | `src/wm/window.zig:1936`, `src/wm/window.zig:2687` |
| C13 | With the repaired policy, the host window of the swallowed terminal has one tab, the swallower, visible, and the terminal is in no host window (HW11). | `Findings.swallower_takes_tab` | `src/wm/window.zig:2687` |
| C14 | With the repaired policy, after the end of the swallow the terminal is a tab after the swallower, not swallowed, with the tags of the swallower (WS11, HW11). | `Findings.terminal_back_after_unswallow` | `src/wm/window.zig:2731` |
| C15 | With the repaired policy, a tab that becomes sticky leaves the host window, which keeps its other tab, and it shows on another tag (HW1, HW11). | `Findings.sticky_shows_after_repair` | `src/wm/window.zig:1793` |
| C16 | The edges of the active index after a tab leaves, as proofs/host-tabs proves them (HW5). | `Findings.removal_edges` | `src/wm/window.zig:2007` |
| C17 | With the repaired policy, a sticky window that stops being sticky gets a host window of its own, with its tags and its one tab active, and it shows (HW11). | `Findings.own_host_after_unsticky` | `src/wm/window.zig:1793`, `src/wm/window.zig:2007` |
| C18 | A window of the host is in a host window exactly when a window of a sandbox with the same decorations, warning and sticky state is (HW1). | `Claims.host_as_sandbox` | `src/lib/tabs.zig:60`, `src/lib/tabs.zig:38`, `src/wm/window.zig:1973` |
| C19 | A window of the host with server side decorations, no warning and not sticky is in a host window (HW1). | `Claims.host_hosted` | `src/lib/tabs.zig:60`, `src/wm/window.zig:1973` |
| C20 | A window that is in no sandbox and not on the host (a window whose sandbox kwm has not read yet) is in no host window (HW1). | `Claims.no_sandbox_no_host` | `src/lib/tabs.zig:60` |

## Not covered

- The join of a new window and the drop of a tab (host.find_for, host.add): proofs/host-tabs. The swallower of the model is a new window that is in no host window yet.
- The order of the focus stack, the outputs and the floating state: the model has one output and tags as one value.
- That the tabs of all host windows stay distinct through the operations: tabs_nodup is a hypothesis of C02 (proofs/host-tabs proves one host window per window).
- The active index after a removal (active_after_removal): proofs/host-tabs; here it only has to exist.
- The geometry, the drawing of the tab bar and the pointer.
- Equivalent mutants of the model: the default of nth in active_item, the fallback 0 of the active index in leave_host (the host window goes when its last tab leaves), and <=? for =? in active_after_removal at the values its callers give.
