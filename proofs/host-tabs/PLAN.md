# HostTabs: what is proven and what to fix

The tabs of the host windows of kwm (src/kwm/tabs.zig, applied in src/kwm/host.zig): which windows share a host window (a new window joins the host window of its sandbox that had the focus last, with its own tags and visible, else one of its own), which tab is active after a new tab, a close, a drag along the tab bar and a drop, and that a window is in at most one host window. The outputs, the geometry of the places, the order of the focus stack, the drawing and the pointer are left out.

26 claims proven, 0 findings open, 1 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | A window is in a host window exactly when it has server side decorations, is in a sandbox and has no sandbox warning; tiled or floating. | `Claims.hosted_iff` | `src/kwm/tabs.zig:37`, `src/kwm/window.zig:1667` |
| C02 | A tab goes into a host window exactly when the two have the same cgroup. | `Claims.can_merge_iff` | `src/kwm/tabs.zig:44` |
| C03 | After a tab goes from a host window with other tabs, the active index is below the new count of tabs. | `Claims.removal_in_range` | `src/kwm/tabs.zig:54`, `src/kwm/tabs.zig:109` |
| C04 | A host window goes exactly when its last tab goes. | `Claims.removal_empties_only_last` | `src/kwm/tabs.zig:54`, `src/kwm/host.zig:107` |
| C05 | When the active tab goes, the tab after it shows; when it was the last tab, the new last tab shows. | `Claims.removal_of_active` | `src/kwm/tabs.zig:54` |
| C06 | When another tab goes, the window of the active tab stays the active window. | `Claims.removal_keeps_window` | `src/kwm/tabs.zig:54`, `src/kwm/tabs.zig:109` |
| C07 | A new tab is the active tab, in the gap it went to, at most at the end, and the host window has one tab more. | `Claims.insert_active` | `src/kwm/tabs.zig:103`, `src/kwm/host.zig:80` |
| C08 | A drop at the gap before or after the tab itself leaves the tabs as they are, with that tab active. | `Claims.move_to_own_gap` | `src/kwm/tabs.zig:66`, `src/kwm/tabs.zig:118` |
| C09 | A drop at another gap keeps the same tabs in another order, and the dropped tab is the active one. | `Claims.move_keeps_tabs` | `src/kwm/tabs.zig:66`, `src/kwm/tabs.zig:118` |
| C10 | The tab stays exactly at the two gaps around it. | `Claims.moved_index_cases` | `src/kwm/tabs.zig:66` |
| C11 | A step by any count lands on a tab of the host window. | `Claims.step_in_range` | `src/kwm/tabs.zig:136` |
| C12 | When a window leaves, no host window has it any more, when no host window had it twice. | `Claims.leave_all` | `src/kwm/host.zig:107` |
| C13 | When a window leaves, every other window keeps its host windows. | `Claims.leave_others` | `src/kwm/host.zig:107` |
| C14 | After a window becomes a tab of a host window, it is in exactly that one host window, and the other windows keep theirs. | `Claims.add_one_host` | `src/kwm/host.zig:80`, `src/kwm/host.zig:107` |
| C15 | With the policy that joins only a host window with the tags of the new window, the new window is in exactly one host window, and that host window has its tags. | `Claims.join_keeps_tags` | `src/kwm/host.zig:180`, `src/kwm/host.zig:187`, `src/kwm/host.zig:96`, `src/kwm/window.zig:1699` |
| C16 | The code has that policy. | `Findings.shipped_policy` | `src/kwm/host.zig:187` |
| C17 | With the policy of the code, the window of F01 gets a host window of its own on its tags, and the host window of the visible tags keeps its tab. | `Findings.join_keeps_rule_tags` | `src/kwm/host.zig:180`, `src/kwm/host.zig:187` |
| C18 | A new window on the visible tags of its sandbox joins after the active tab, as the active tab. | `Findings.join_on_same_tags` | `src/kwm/host.zig:80`, `src/kwm/host.zig:180` |
| C19 | A window of another sandbox gets a host window of its own. | `Findings.join_other_sandbox` | `src/kwm/tabs.zig:44`, `src/kwm/host.zig:180` |
| C20 | The edges of a close: the first of three tabs while the last is active, the active middle tab, the active last tab, the only tab. | `Findings.removal_edges` | `src/kwm/tabs.zig:54` |
| C21 | The edges of a drop: the gap before the first tab, the gap after the last tab, the gap after the tab itself. | `Findings.move_edges` | `src/kwm/tabs.zig:66`, `src/kwm/tabs.zig:118` |
| C22 | A drop from another host window: the window leaves it (it goes when it was its last tab), and is the active tab of the target at the gap of the drop, in one host window. | `Findings.drop_moves_between_hosts` | `src/kwm/host.zig:80`, `src/kwm/host.zig:107` |
| C23 | A step forward from the last tab is the first tab. | `Findings.step_wraps` | `src/kwm/tabs.zig:136` |
| C24 | When the last tab goes, no tab is left and the active index is 0, as in Zig. | `Findings.removal_of_last` | `src/kwm/tabs.zig:109`, `src/kwm/host.zig:107` |
| C25 | A host window on tags that do not show is never joined, and a new host window shows its one tab. | `Findings.join_hidden_tags` | `src/kwm/host.zig:180`, `src/kwm/host.zig:187` |
| C26 | A window on new tags leaves its host window, which keeps its other tabs, and gets a host window of its own on an empty tag, or joins the host window of its sandbox on tags that show. | `Findings.retag_joins_or_own` | `src/kwm/window.zig:416`, `src/kwm/window.zig:1699`, `src/kwm/host.zig:180` |

## Repaired

| Finding | What was wrong | Test | Claim |
| --- | --- | --- | --- |
| F01 | A new window with the tags of a window rule joined the host window of the visible tags | `Findings.join_keeps_rule_tags (the model); the Zig test of tabs.zig covers the index rules, and nix/test-tabs.sh the join on the same tags.` | C15 |

## Not covered

- The order of the focus stack: the model takes the list order of the host windows as the order of the focus stack.
- The outputs: a host window is on one output; the model has tags only.
- The floating state: a host window is tiled or floating with all its tabs; a new window joins only a host window with its floating state, a dropped window takes the state of the host window, and a window that changes its state gets a host window of its own (set_floating). The model has no floating state.
- Sticky windows and windows on several tags: a tag mask is one value in the model.
- The geometry of the place of a host window, and that a hidden tab keeps it (host.sync_geometry, Window.manage).
- The drawing of the tab bar (tab_bar.zig, tab_row.zig) and the pointer (the hit tests, the drag along the tab bar); tab_bar.zig has Zig tests.
- The Zig tests of tabs.zig run in `zig build test`, not in this gate.
