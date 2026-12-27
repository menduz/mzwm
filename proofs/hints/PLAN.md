# Hints: what is proven and what to fix

The labels of the keyboard hints of kwm (FEATURES.md KH4, KH5, KH6; src/lib/hints/labels.zig: its constants through bind.py, its decisions through its tests, the check zig-tests, and the mutants): the digit labels of the tabs (one digit up to 10 tabs, else the digit of the pane and the digit of the place), the letter labels of the other elements on the key grid of 3 rows of 10 keys (the matching of 30 elements or fewer: the owner of a cell gets its key, the others the nearest free key; more elements: the grid in each cell, no key for a grid with one cell, numbering for elements that the grids cannot separate), and that no label starts another label.

17 claims proven, 0 findings open, 1 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | The key that an element without its own cell key gets is free, and no free key is nearer to its cell (KH5). | `Claims.nearest_is_nearest` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:254`, `src/lib/hints/labels.zig:261` |
| C02 | With 30 elements or fewer in valid cells, the matching gives each element a key, and no two elements the same key (KH5, KH6). | `Claims.matching_nodup` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:273` |
| C03 | Each element of the grid has exactly one label (KH5). | `Claims.grid_complete` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:309` |
| C04 | No letter label starts another letter label, at any number of elements (KH5, KH6). | `Claims.grid_prefix_free` | `FEATURES.md:1483`, `FEATURES.md:1500`, `src/lib/hints/labels.zig:309` |
| C05 | With 30 elements or fewer, each label is one key (KH5). | `Claims.grid_one_key` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:309` |
| C06 | With 30 elements or fewer, the element of the highest priority in a cell has the key of its cell (KH5). | `Claims.grid_owner` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:273`, `src/lib/hints/labels.zig:309` |
| C07 | An element alone in its cell has the key of its cell as its label, at any number of elements (KH5). | `Claims.grid_alone` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:309` |
| C08 | With more than 30 elements in more than one cell, the first key of each label is the key of the cell of its element (KH5). | `Claims.grid_first_key` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:309` |
| C09 | With 10 tabs or fewer, the tab i in the order of reading has the digit i (KH4). | `Claims.tabs_few` | `FEATURES.md:1472`, `src/lib/hints/labels.zig:166` |
| C10 | With more than 10 tabs, the tab of a pane with one tab, among the first 10 panes, has the digit of its pane (KH4). | `Claims.tabs_alone` | `FEATURES.md:1472`, `src/lib/hints/labels.zig:166` |
| C11 | With more than 10 tabs, a tab among the first 10 of a pane with more tabs, among the first 10 panes, has the digit of its pane and then the digit of its place (KH4). | `Claims.tabs_in_pane` | `FEATURES.md:1472`, `src/lib/hints/labels.zig:166` |
| C12 | No digit label starts another digit label (KH4, KH6). | `Claims.tabs_prefix_free` | `FEATURES.md:1472`, `FEATURES.md:1500`, `src/lib/hints/labels.zig:166` |
| C13 | Each tab has a digit label or goes to the letters (KH4). | `Claims.tabs_complete` | `FEATURES.md:1472`, `src/lib/hints/labels.zig:166` |
| C14 | No label of the hints starts another one, and a label of digits never starts a label of letters (KH6). | `Claims.hints_prefix_free` | `FEATURES.md:1462`, `FEATURES.md:1472`, `FEATURES.md:1483`, `FEATURES.md:1500`, `src/lib/hints/labels.zig:117` |
| C15 | Each element, a tab or another element, has exactly one hint (KH3, KH4, KH5). | `Claims.hints_complete` | `FEATURES.md:1462`, `FEATURES.md:1472`, `FEATURES.md:1483`, `src/lib/hints/labels.zig:117` |
| C16 | 31 elements with the same center get labels of 2 keys with the rule of one cell (KH5). | `Findings.repaired_two_keys` | `FEATURES.md:1483`, `src/lib/hints/labels.zig:309` |
| C17 | The key grid of the model (30 keys, 10 columns, 3 rows), the 10 digits and the 4 levels of the grids are those of labels.zig (KH4, KH5). | `Binding.constants_agree` | `src/lib/hints/labels.zig:24`, `src/lib/hints/labels.zig:25`, `src/lib/hints/labels.zig:26`, `src/lib/hints/labels.zig:28`, `src/lib/hints/labels.zig:31` |

## Repaired

| Finding | What was wrong | Test | Claim |
| --- | --- | --- | --- |
| F01 | A grid with all the elements in one cell added a key that separates nothing | `Findings.repaired_two_keys; a Zig test of src/lib/hints.zig with the same 31 elements when the code lands.` | C16 |

## Not covered

- The cells of an element: the model takes the path of cells of its center as given; the division of the output into cells (the edges of a cell, an element on an edge) is for the Zig tests.
- The order of reading and the priority of the kinds (KH3): the model takes the elements in the order of priority as given.
- The tap, the hint mode, the typed keys, the action, the accessibility bus and the look (KH1, KH2, KH7 to KH11): no decision on labels; Zig tests and headless tests.
- The quality of the places of the keys beyond the claims (for example how far the nearest free key is): the playground shows it.
