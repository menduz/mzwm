(* The finding of the model on the first text of KH5: a grid where all the
   elements are in one cell added a key that separates nothing. *)

From Stdlib Require Import List Arith.
Import ListNotations.
From Hints Require Import Model.

(* The grid of the first text: without the rule of one cell. *)
Fixpoint grid_v0 (fuel : nat) (es : list elem) : list (nat * label) :=
  if length es <=? keys
  then combine (map id es) (map (fun k => [G k]) (matching (map cell es)))
  else match fuel with
       | 0 => enumerate es
       | S f =>
           flat_map (fun k =>
             match in_cell k es with
             | [e] => [(id e, [G k])]
             | g => map (fun l => (fst l, G k :: snd l)) (grid_v0 f (map inner g))
             end) (seq 0 keys)
       end.

(* 31 elements with the same center. *)
Definition same_center := map (fun i => (i, [5; 5; 5; 5; 5])) (seq 0 31).

(* The first text: each label has 6 keys. *)
Example v0_six_keys : map (fun x => length (snd x)) (grid_v0 depth same_center) = repeat 6 31.
Proof. vm_compute; reflexivity. Qed.

(* The repaired text: each label has 2 keys, the least for 31 labels. *)
Example repaired_two_keys : map (fun x => length (snd x)) (grid depth same_center) = repeat 2 31.
Proof. vm_compute; reflexivity. Qed.
