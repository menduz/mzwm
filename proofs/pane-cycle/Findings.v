(* The edges, as the Zig tests of split_tree.zig. *)
From Stdlib Require Import Arith.PeanoNat List.
Import ListNotations.
From PaneCycle Require Import Model.

(* pane_step and pane_entry: the next pane of three, none past the last;
   the previous pane, none before the first; the first or the last pane. *)
Example pane_step_edges :
  pane_step 0 3 true = Some 1 /\ pane_step 2 3 true = None /\
  pane_step 2 3 false = Some 1 /\ pane_step 0 3 false = None /\
  pane_step 0 1 true = None /\ pane_step 0 1 false = None /\
  pane_entry 3 true = 0 /\ pane_entry 3 false = 2 /\ pane_entry 1 false = 0.
Proof. repeat split. Qed.

(* A window, a host window of three panes, a window: forward from the
   first window goes into the first pane, then through the panes, then to
   the last window, then around to the first one; backward from the last
   window goes into the last pane. One host window alone: around its
   panes. *)
Example cycle_edges :
  cycle [1; 3; 1] 0 0 true = (1, 0) /\
  cycle [1; 3; 1] 1 0 true = (1, 1) /\
  cycle [1; 3; 1] 1 2 true = (2, 0) /\
  cycle [1; 3; 1] 2 0 true = (0, 0) /\
  cycle [1; 3; 1] 2 0 false = (1, 2) /\
  cycle [1; 3; 1] 0 0 false = (2, 0) /\
  cycle [2] 0 1 true = (0, 0) /\
  cycle [2] 0 0 false = (0, 1) /\
  cycle [1] 0 0 true = (0, 0).
Proof. repeat split. Qed.

(* The ranks in the cycle of a window, a host window of three panes and a
   window: 0, then 1 to 3, then 4, of 5; a window has one pane at least. *)
Example rank_edges :
  rank [1; 3; 1] 0 0 = 0 /\ rank [1; 3; 1] 1 0 = 1 /\ rank [1; 3; 1] 1 2 = 3 /\
  rank [1; 3; 1] 2 0 = 4 /\ total [1; 3; 1] = 5 /\ counts_pos [1; 3; 1].
Proof.
  repeat split. intros c H. simpl in H. repeat destruct H as [<- | H]; auto. contradiction.
Qed.
