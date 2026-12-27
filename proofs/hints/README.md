# The labels of the keyboard hints

A Rocq model of the labels of the keyboard hints of kwm (FEATURES.md KH4,
KH5, KH6): the digits of the tabs, the letters of the key grid for the
other elements, and that no label starts another label.

- `Model.v`: the rules, as pure functions (`tab_labels`, `matching`,
  `grid`, `hints`).
- `Claims.v`: the theorems (`proof.json` lists them with their features).
- `Findings.v`: the first text of KH5, which gave labels of 6 keys to 31
  elements with the same center (F01, repaired in the text).
- `Binding.v`: the constants of the model are those of
  `src/lib/hints/labels.zig` (`Shipped.v`, made by `bind.py`).

The code is `src/lib/hints/labels.zig`: `bind.py` reads its constants, and
the check `zig-tests` (`zig-test.sh`) runs its tests, which hold the
examples of `Claims.v` and a random test of KH6; each mutant of
`proof.json` changes one decision of the Zig, and the check rejects it.

    ./gate check | record --because "..." | drift | mutants --auto | report --write
