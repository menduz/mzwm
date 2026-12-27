(* The constants of the model are the constants of labels.zig (Shipped.v,
   made by bind.py). *)

From Stdlib Require Import Arith.
From Hints Require Import Model Shipped.

Example constants_agree :
  keys = shipped_keys /\ cols = shipped_cols /\ keys / cols = shipped_rows /\
  digits = shipped_digits /\ depth = shipped_depth.
Proof. repeat split. Qed.
