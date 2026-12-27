# PaneCycle: what is proven and what to fix

The focus through the panes of kwm: focus_iter with panes = true (src/wm/context.zig) goes through the panes of the host window of the focused window first (split_tree.pane_step, host.pane_step), then to the next or the previous window of FO2, at its first pane forward and its last pane backward (split_tree.pane_entry, host.pane_entry), around the end (HW25). The windows that show are a list of pane counts in the order of the layout; how FO2 finds them (the tags, the output, skip) and the scroller without wrap are left out.

8 claims proven, 0 findings open, 0 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | A step of focus_iter with panes keeps the focus on a window that shows and on a pane of it (HW25). | `Claims.cycle_valid` | `src/lib/tabs/split_tree.zig:336`, `src/lib/tabs/split_tree.zig:345`, `src/wm/context.zig:735` |
| C02 | A step forward from a pane that is not the last one goes to the next pane of the same host window, a step backward from a pane that is not the first one to the previous pane (HW25). | `Claims.cycle_panes_first` | `src/lib/tabs/split_tree.zig:336`, `src/wm/host.zig:370`, `src/wm/context.zig:740` |
| C03 | Past the last pane forward, or the first pane backward, the focus goes to the next or the previous window, at its first pane forward and at its last pane backward (HW25). | `Claims.cycle_enters` | `src/lib/tabs/split_tree.zig:336`, `src/lib/tabs/split_tree.zig:345`, `src/wm/host.zig:380`, `src/wm/context.zig:775` |
| C04 | A step forward then a step backward comes back to the same pane, and a step backward then a step forward too (HW25). | `Claims.cycle_back` | `src/lib/tabs/split_tree.zig:336`, `src/lib/tabs/split_tree.zig:345`, `src/wm/context.zig:735`, `src/wm/context.zig:764`, `src/wm/context.zig:775` |
| C05 | The panes of the windows that show are one cycle: a step forward goes to the next pane of that cycle, from the last pane of the last window to the first pane of the first window, so the steps forward visit every pane once before they come back; one host window alone goes around its panes (HW25). | `Claims.cycle_rank` | `src/lib/tabs/split_tree.zig:336`, `src/lib/tabs/split_tree.zig:345`, `src/wm/context.zig:735`, `src/wm/context.zig:764`, `src/wm/context.zig:775` |
| C06 | The edges of the step through the panes and of the entry pane, as the Zig test (HW25). | `Findings.pane_step_edges` | `src/lib/tabs/split_tree.zig:336`, `src/lib/tabs/split_tree.zig:345` |
| C07 | The edges of focus_iter with panes: into the first pane, through the panes, out to the next window, around the end, backward into the last pane, one host window alone (HW25). | `Findings.cycle_edges` | `src/lib/tabs/split_tree.zig:336`, `src/lib/tabs/split_tree.zig:345`, `src/wm/context.zig:764`, `src/wm/context.zig:775` |
| C08 | The edges of the one cycle: the ranks of the panes of a window, a host window of three panes and a window, and their total (HW25). | `Findings.rank_edges` | `src/lib/tabs/split_tree.zig:336`, `src/lib/tabs/split_tree.zig:345` |

## Not covered

- Which windows show and their order: FO2 and the layouts (context.zig, utils.cycle_list); the model takes the list of the windows that show, each with the count of its panes.
- skip of FO2 (floating, nonfloating): it removes windows from that list, not panes.
- The scroller without wrap (disable_wrap_around_for_scroller): the step stops at the ends; the model wraps around.
- The focus of a pane: the focus of its active tab (host.activate), proven in proofs/host-panes (HW17).
- The keys: Alt+Tab and Alt+Shift+Tab in config.def.zon and in mzde; nix/test-panes.sh presses them in river.
