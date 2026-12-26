(* The edges of the decisions of the activity, with the code (Shipped.v). *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
From Activity Require Import Model Shipped Claims.

(* A Claude Code task in a terminal without the focus: the lock starts, the
   window is busy without activity; the lock ends, the window has activity;
   the focus ends it. With the focus the end of the task is no activity. *)
Example task_edges :
  let s1 := shipped_step (State false 0 false) e_lock_start false in
  let s2 := shipped_step s1 e_lock_end false in
  let s3 := shipped_step s2 e_focus true in
  shipped_busy s1 = true /\ activity s1 = false /\
  shipped_busy s2 = false /\ activity s2 = true /\
  activity s3 = false /\
  activity (shipped_step (shipped_step (State false 0 false) e_lock_start true) e_lock_end true) = false.
Proof. repeat split. Qed.

(* A video (an idle inhibitor) and a lock: the window stays busy until both
   end; a lock end without a start keeps the count at 0. *)
Example busy_edges :
  let s1 := shipped_step (shipped_step (State false 0 false) (e_idle true) false) e_lock_start false in
  let s2 := shipped_step s1 (e_idle false) false in
  let s3 := shipped_step s2 e_lock_end false in
  shipped_busy s1 = true /\ shipped_busy s2 = true /\ activity s2 = false /\
  shipped_busy s3 = false /\ activity s3 = true /\
  locks (shipped_step (State false 0 false) e_lock_end false) = 0.
Proof. repeat split. Qed.

(* The requests: a token of kwm presents also a window with the focus; a
   foreign one marks only a window without the focus. *)
Example request_edges :
  shipped_on_activation true true = present /\ shipped_on_activation true false = present /\
  shipped_on_activation false true = none /\ shipped_on_activation false false = attention.
Proof. repeat split. Qed.
