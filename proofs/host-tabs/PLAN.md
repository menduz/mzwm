# HostTabs: what is proven and what to fix

The tabs of the host windows of kwm (src/lib/tabs.zig, applied in src/wm/host.zig): which windows share a host window (the windows of a sandbox, and the windows of the host as those of one sandbox, apart from every sandbox, HW1; a new window joins the host window of its sandbox that had the focus last, with its own tags and visible, else one of its own), which tab is active after a new tab, a close, a drag along the tab bar and a drop, that a window is in at most one host window, that a host window moved by the pointer (its tag, the empty part of its tab bar, the pointer binding, or the title area of the bar while it shows its tabs) floats, is tiled and merges with all its tabs (HW21, HW22), and that a tab moved alone leaves it. The outputs, the geometry of the places, the order of the focus stack, the drawing and the pointer are left out. A change of the tags or of the output of a tab moves its host window with all its tabs (HW23).

47 claims proven, 0 findings open, 1 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | A window is in a host window exactly when it has server side decorations, is in a sandbox or on the host, and has no sandbox warning; tiled or floating (HW1). | `Claims.hosted_iff` | `src/lib/tabs.zig:59`, `src/wm/window.zig:1944` |
| C02 | A tab goes into a host window exactly when the two have the same cgroup: the name of a sandbox, or the host (HW1). | `Claims.can_merge_iff` | `src/lib/tabs.zig:67` |
| C03 | After a tab goes from a host window with other tabs, the active index is below the new count of tabs. | `Claims.removal_in_range` | `src/lib/tabs.zig:77`, `src/lib/tabs.zig:141` |
| C04 | A host window goes exactly when its last tab goes. | `Claims.removal_empties_only_last` | `src/lib/tabs.zig:77`, `src/wm/host.zig:235` |
| C05 | When the active tab goes, the tab after it shows; when it was the last tab, the new last tab shows. | `Claims.removal_of_active` | `src/lib/tabs.zig:77` |
| C06 | When another tab goes, the window of the active tab stays the active window. | `Claims.removal_keeps_window` | `src/lib/tabs.zig:77`, `src/lib/tabs.zig:141` |
| C07 | A new tab is the active tab, in the gap it went to, at most at the end, and the host window has one tab more. | `Claims.insert_active` | `src/lib/tabs.zig:135`, `src/wm/host.zig:187` |
| C08 | A drop at the gap before or after the tab itself leaves the tabs as they are, with that tab active. | `Claims.move_to_own_gap` | `src/lib/tabs.zig:89`, `src/lib/tabs.zig:150` |
| C09 | A drop at another gap keeps the same tabs in another order, and the dropped tab is the active one. | `Claims.move_keeps_tabs` | `src/lib/tabs.zig:89`, `src/lib/tabs.zig:150` |
| C10 | The tab stays exactly at the two gaps around it. | `Claims.moved_index_cases` | `src/lib/tabs.zig:89` |
| C11 | A step by any count lands on a tab of the host window. | `Claims.step_in_range` | `src/lib/tabs.zig:168` |
| C12 | When a window leaves, no host window has it any more, when no host window had it twice. | `Claims.leave_all` | `src/wm/host.zig:235` |
| C13 | When a window leaves, every other window keeps its host windows. | `Claims.leave_others` | `src/wm/host.zig:235` |
| C14 | After a window becomes a tab of a host window, it is in exactly that one host window, and the other windows keep theirs. | `Claims.add_one_host` | `src/wm/host.zig:187`, `src/wm/host.zig:235` |
| C15 | With the policy that joins only a host window with the tags of the new window, the new window is in exactly one host window, and that host window has its tags. | `Claims.join_keeps_tags` | `src/wm/host.zig:583`, `src/wm/host.zig:590`, `src/wm/host.zig:224`, `src/wm/window.zig:1978` |
| C16 | The code has that policy. | `Findings.shipped_policy` | `src/wm/host.zig:590` |
| C17 | With the policy of the code, the window of F01 gets a host window of its own on its tags, and the host window of the visible tags keeps its tab. | `Findings.join_keeps_rule_tags` | `src/wm/host.zig:583`, `src/wm/host.zig:590` |
| C18 | A new window on the visible tags of its sandbox joins after the active tab, as the active tab. | `Findings.join_on_same_tags` | `src/wm/host.zig:187`, `src/wm/host.zig:583` |
| C19 | A window of another sandbox gets a host window of its own. | `Findings.join_other_sandbox` | `src/lib/tabs.zig:67`, `src/wm/host.zig:583` |
| C20 | The edges of a close: the first of three tabs while the last is active, the active middle tab, the active last tab, the only tab. | `Findings.removal_edges` | `src/lib/tabs.zig:77` |
| C21 | The edges of a drop: the gap before the first tab, the gap after the last tab, the gap after the tab itself. | `Findings.move_edges` | `src/lib/tabs.zig:89`, `src/lib/tabs.zig:150` |
| C22 | A drop from another host window: the window leaves it (it goes when it was its last tab), and is the active tab of the target at the gap of the drop, in one host window. | `Findings.drop_moves_between_hosts` | `src/wm/host.zig:187`, `src/wm/host.zig:235` |
| C23 | A step forward from the last tab is the first tab. | `Findings.step_wraps` | `src/lib/tabs.zig:168` |
| C24 | When the last tab goes, no tab is left and the active index is 0, as in Zig. | `Findings.removal_of_last` | `src/lib/tabs.zig:141`, `src/wm/host.zig:235` |
| C25 | A host window on tags that do not show is never joined, and a new host window shows its one tab. | `Findings.join_hidden_tags` | `src/wm/host.zig:583`, `src/wm/host.zig:590` |
| C27 | After a host window merges into another one, the target has the tabs of both, one more for each tab of the moved host window (HW22). | `Claims.merge_into_tabs` | `src/lib/tabs.zig:178`, `src/wm/host.zig:355` |
| C28 | The tabs of the moved host window are next to each other at the gap of the drop, in their order, and the tabs of the target keep their order around them (HW22). | `Claims.merge_into_order` | `src/lib/tabs.zig:178`, `src/wm/host.zig:355` |
| C29 | The active tab of the moved host window is the active tab of the target, in range (HW22). | `Claims.merge_into_active` | `src/lib/tabs.zig:99`, `src/lib/tabs.zig:178`, `src/wm/host.zig:355` |
| C30 | After the merge, the moved host window is gone (HW22). | `Claims.merge_src_goes` | `src/wm/host.zig:355`, `src/wm/context.zig:1022` |
| C31 | The other host windows stay as they are (HW22). | `Claims.merge_others` | `src/wm/host.zig:355`, `src/wm/context.zig:1022` |
| C32 | A drop of a host window on its own tab bar changes nothing (HW22). | `Claims.merge_same` | `src/wm/context.zig:1022` |
| C33 | After the merge, each window of the moved host window is in a host window exactly when that host window is the target (HW22). | `Claims.merge_moves_windows` | `src/wm/host.zig:355`, `src/wm/context.zig:1022` |
| C34 | The code has the active tab of the model after a merge (HW22). | `Findings.shipped_merged_active` | `src/lib/tabs.zig:99` |
| C35 | A host window of one tab merges as the drop of its window (HW22, HW10). | `Findings.merge_one_is_drop` | `src/lib/tabs.zig:178`, `src/wm/host.zig:187`, `src/wm/host.zig:355` |
| C36 | The edges of a merge: the first gap, a gap past the end, the active tab stays active, the other host windows stay (HW22). | `Findings.merge_edges` | `src/lib/tabs.zig:178`, `src/wm/host.zig:355` |
| C37 | A move of the host window keeps its tabs, in their order, in that host window, and all of them take the new state: they float with the drag, and are tiled with the drop at an edge (HW21). | `Claims.bar_move_keeps_tabs` | `src/wm/host.zig:337`, `src/wm/window.zig:1564`, `src/wm/window.zig:1658`, `src/wm/context.zig:1022` |
| C39 | A move of one tab that floats it puts that tab alone in a host window of its own, the other tabs keep their host window with their states, and the host window goes with its last tab (HW9, HW11, HW21). | `Claims.tab_drag_takes_out` | `src/wm/window.zig:1564`, `src/wm/window.zig:1658` |
| C40 | After the float of a drag or the tile of a drop, of the host window or of one tab, every host window is tiled or floating with all its tabs (HW1, HW21). | `Claims.move_uniform` | `src/wm/host.zig:337`, `src/wm/window.zig:1564`, `src/wm/window.zig:1658`, `src/wm/context.zig:1022` |
| C42 | The code moves the host window exactly when the press was not on a tab and not on the title in the bar (HW21). | `Findings.shipped_whole_host_iff` | `src/wm/seat.zig:1138` |
| C43 | The edges of a drag with the decision of the code: by the tag, a host window of two tabs floats with both; by a tab, that tab floats alone and the other stays tiled; a lone tab is a host window of its own either way; a drop at an edge tiles both; a drag from the bar moves the window alone (HW21). | `Findings.drag_edges` | `src/wm/seat.zig:1138`, `src/wm/window.zig:1564`, `src/wm/host.zig:337` |
| C44 | The code moves the host window with all its tabs on a change of the tags of a tab; bind.py reads it from set_tag (HW23). | `Findings.shipped_retag` | `src/wm/window.zig:471` |
| C45 | A change of the tags of a tab keeps the tabs and the active tab of every host window: all the tabs move together, and the active tab stays active (HW23). | `Claims.retag_keeps_tabs` | `src/wm/window.zig:471`, `src/wm/window.zig:494`, `src/wm/window.zig:421`, `src/wm/host.zig:302`, `src/wm/host.zig:314` |
| C46 | A change of the tags of a tab keeps the host windows and their identities: no host window goes, and none joins another (HW23). | `Claims.retag_keeps_hosts` | `src/wm/window.zig:471`, `src/wm/host.zig:302` |
| C47 | After a change of the tags of a tab, its host window has the new tags and every other host window keeps its tags (HW23). | `Claims.retag_tags` | `src/wm/window.zig:471`, `src/wm/host.zig:302` |
| C48 | A change of the tags of a tab leaves every window in the host windows it was in: no tab leaves, none joins (HW23). | `Claims.retag_keeps_membership` | `src/wm/window.zig:471`, `src/wm/host.zig:302` |
| C49 | A host window of two tabs on new tags next to a host window of its sandbox there: both tabs take the tags, the active tab stays active, and the two host windows stay apart; the code before HW23 made the tab leave and join (HW23). | `Findings.retag_moves_host_with_tabs` | `src/wm/window.zig:471`, `src/wm/host.zig:302`, `src/wm/window.zig:1978` |
| C50 | A window of the host is in a host window exactly when a window of a sandbox with the same decorations and warning is (HW1). | `Claims.hosted_host_as_sandbox` | `src/lib/tabs.zig:59`, `src/wm/window.zig:1944` |

## Repaired

| Finding | What was wrong | Test | Claim |
| --- | --- | --- | --- |
| F01 | A new window with the tags of a window rule joined the host window of the visible tags | `Findings.join_keeps_rule_tags (the model); the Zig test of tabs.zig covers the index rules, and nix/test-tabs.sh the join on the same tags.` | C15 |

## Not covered

- The order of the focus stack: the model takes the list order of the host windows as the order of the focus stack.
- The outputs: a host window is on one output; the model has tags only.
- Sticky windows and windows on several tags: a tag mask is one value in the model.
- The geometry of the place of a host window, and that a hidden tab keeps it (host.sync_geometry, Window.manage).
- The drawing of the tab bar (tab_bar.zig, tab_row.zig) and the pointer (the hit tests, the drag along the tab bar); tab_bar.zig has Zig tests.
- The Zig tests of tabs.zig run in `zig build test`, not in this gate.
- The floating state: the model of HW21 has the windows of one host window with their states, without tags and keys; a new window joins only a host window with its floating state, and a dropped window takes the state of the host window (set_floating in context.drop_window), which the model does not relate to the merge.
