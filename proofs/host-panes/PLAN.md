# HostPanes: what is proven and what to fix

The panes of a host window of kwm (src/lib/tabs/split_tree.zig, applied in src/wm/host.zig): a drop on a pane splits it with a new pane on one side or joins its tabs, the removal of a pane gives its place to its sibling and the focus to the first pane of the sibling, the focus of a tab focuses its pane, the panes divide the place of the host window with a band between the sides of a split, and the ratio of a split stays within the minimum of each side (HW14, HW15, HW17, HW18, HW19). The drawing of the rows and the bands, the pointer, the outputs and the other host windows are left out.

24 claims proven, 0 findings open, 0 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | A split of a pane adds one pane, the new one, next to the pane that splits: before it at the left or above, after it at the right or below; the other panes stay in their order (HW14, HW18). | `Claims.split_adds_pane` | `src/lib/tabs/split_tree.zig:172`, `src/lib/tabs/split_tree.zig:52`, `src/wm/host.zig:364` |
| C02 | After a split, the tabs of the tree are the tabs of before, with the tabs of the new pane next to the tabs of the pane that splits (HW18). | `Claims.split_tabs` | `src/lib/tabs/split_tree.zig:172`, `src/wm/host.zig:364` |
| C03 | The new pane of a split has the tabs of the drop, with its active tab (HW18). | `Claims.split_new_pane` | `src/lib/tabs/split_tree.zig:172`, `src/wm/host.zig:364` |
| C04 | The pane that splits keeps its tabs and its active tab (HW18). | `Claims.split_keeps_pane` | `src/lib/tabs/split_tree.zig:172` |
| C05 | The split of a pane has the layout of the direction, the new pane first with the share at the left or above, else second with the rest of the share (HW18). | `Claims.split_shape` | `src/lib/tabs/split_tree.zig:172`, `src/lib/tabs/split_tree.zig:52` |
| C06 | When a pane of a host window with panes goes, only that pane goes: the other panes stay, in their order (HW19). | `Claims.remove_pane_goes` | `src/lib/tabs/split_tree.zig:194`, `src/wm/host.zig:232` |
| C07 | When a pane goes, its sibling is a node of the tree after the removal, with all its panes (HW19). | `Claims.remove_sibling_stays` | `src/lib/tabs/split_tree.zig:194`, `src/lib/tabs/split_tree.zig:218`, `src/wm/host.zig:232` |
| C08 | After a pane goes, the focused pane is a pane of the tree: the first pane of the sibling when the pane had the focus, else the same pane (HW19). | `Claims.focus_after_in_tree` | `src/wm/host.zig:232`, `src/wm/host.zig:252`, `src/lib/tabs/split_tree.zig:298` |
| C09 | The focus of a tab focuses its pane, and the tab is the active tab of that pane: the window of the host window in the layout (HW17). | `Claims.activate_focus` | `src/wm/host.zig:111`, `src/wm/host.zig:270` |
| C10 | The places of the panes are one for each pane, in the order of the panes (HW15). | `Claims.slots_panes` | `src/lib/tabs/split_tree.zig:148`, `src/wm/host.zig:431` |
| C11 | The first side of a split leaves the band and the second side (HW15). | `Claims.first_size_fits` | `src/lib/tabs/split_tree.zig:393` |
| C12 | A split of two panes divides its place: the first side gets round(ratio × (size − gap)), the band gap, the second side the rest, side by side or one above the other (HW15). | `Claims.split_divides` | `src/lib/tabs/split_tree.zig:148`, `src/lib/tabs/split_tree.zig:393`, `src/wm/host.zig:431` |
| C13 | The ratio after a drag of the band is between its limits (HW15). | `Claims.ratio_at_bounds` | `src/lib/tabs/split_tree.zig:468`, `src/wm/host.zig:394` |
| C14 | When the split has room for the minimum on both sides, each side keeps the minimum after a drag of the band (HW15). | `Claims.ratio_at_keeps_min` | `src/lib/tabs/split_tree.zig:468`, `src/wm/host.zig:394` |
| C15 | A drop goes to the center of a pane exactly when the point is the zone or more from every edge (HW18). | `Claims.drop_center_iff` | `src/lib/tabs/split_tree.zig:407`, `src/wm/context.zig:1026` |
| C16 | A drop at an edge goes to the nearest edge; on a tie, the left and the right come before the top and the bottom (HW18). | `Claims.drop_edge_nearest` | `src/lib/tabs/split_tree.zig:407`, `src/wm/context.zig:1026` |
| C17 | The edges of a split: at the right with one half, then below with a quarter; the panes and the tabs in their order (HW18). | `Findings.split_right_then_down` | `src/lib/tabs/split_tree.zig:172`, `src/lib/tabs/split_tree.zig:52` |
| C18 | The places of three panes in 104 × 84 with a band of 4, as the Zig test (HW15). | `Findings.slots_of_three` | `src/lib/tabs/split_tree.zig:148`, `src/lib/tabs/split_tree.zig:393` |
| C19 | The edges of a removal: the sibling takes the place, the last pane stays (the host window goes), and the focus follows (HW19). | `Findings.remove_edges` | `src/lib/tabs/split_tree.zig:194`, `src/lib/tabs/split_tree.zig:218`, `src/wm/host.zig:232`, `src/wm/host.zig:252` |
| C20 | The edges of the focus of a tab: its pane is the focused one, and it is the window in the layout (HW17). | `Findings.activate_edges` | `src/wm/host.zig:111`, `src/wm/host.zig:270` |
| C21 | The edges of the direction of a drop, as the Zig test (HW18). | `Findings.drop_direction_edges` | `src/lib/tabs/split_tree.zig:407` |
| C22 | The edges of the part of the overlay of a drop (HW18). | `Findings.drop_part_edges` | `src/lib/tabs/split_tree.zig:424` |
| C23 | The edges of the ratio after a drag of the band, as the Zig test (HW15). | `Findings.ratio_at_edges` | `src/lib/tabs/split_tree.zig:468` |
| C24 | The edges of the size of the first side of a split (HW15). | `Findings.first_size_edges` | `src/lib/tabs/split_tree.zig:393` |

## Not covered

- The drawing: the rows of tabs of the panes (HW16), the bands (band_fills, band_place) and the border of a host window with panes (host_frame, row_inside, pane_has_row: HW15, HW20) have Zig tests in split_tree.zig, and nix/test-panes.sh runs the panes in river.
- The pointer: which pane is under the pointer, and the drag of a band (seat.zig); the model takes the point in the pane.
- The ratio is a rational num / den in the model and an f64 in the Zig; ratio_at is in per mille.
- The other host windows, the tags and the outputs: proofs/host-tabs and proofs/visibility.
- The geometry of the windows of the panes between two manage sequences (pane_rect of window.zig).
