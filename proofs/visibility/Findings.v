(* The findings F01 and F02: the policy of the code (Shipped.v, generated
   from tabs.zig and window.zig) against FEATURES.md HW1 and HW11. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From Visibility Require Import Model Shipped Claims.

(* The code: tabs.hosted ignores the sticky state, and the swallow leaves
   the host window alone. *)
Theorem shipped_policy : shipped = Policy false false.
Proof. reflexivity. Qed.

(* A window of a sandbox with server side decorations, on the tags tag. *)
Definition plain (tag : nat) : win := Win tag false false true true false false.
Definition A0 : attrs := fun _ => plain 1.

(* F01: the host window on the tags 1 holds the active tab 10 and the sticky
   tab 11. The output shows the tags 2: 11 is hidden, although it is sticky
   (TG10) and not swallowed. *)
Definition A1 : attrs := fun x => if x =? 11 then Win 1 true false true true false false else plain 1.
Definition ws1 : world := [Host 1 [10; 11] 0].

Example sticky_tab_hidden :
  hosted (Policy false false) (A1 11) = true /\ sticky (A1 11) = true /\
  swallowed (A1 11) = false /\ visible A1 ws1 2 11 = false.
Proof. repeat split; reflexivity. Qed.

(* With the repaired policy, the tab 11 that becomes sticky leaves the host
   window, which keeps 10, and 11 shows on the tags 2. *)
Example sticky_shows_after_repair :
  let A := sticky_attrs A0 11 true in
  let ws := make_sticky_world repaired ws1 11 in
  hosted repaired (A 11) = false /\ ws = [Host 1 [10] 0] /\ visible A ws 2 11 = true.
Proof. intros A ws. repeat split; reflexivity. Qed.

(* F02: the window 20 swallows the terminal 10, the one tab of its host
   window. With the code, 20 joins after 10, and 10 stays a tab, swallowed. A
   press on the tab 10: no tab of the host window is visible. *)
Definition ws0 : world := [Host 1 [10] 0].

Example swallowed_tab_hides_host :
  let A := swallow_attrs A0 10 20 in
  let ws := activate (swallow_world (Policy false false) ws0 10 20) 10 in
  ws = [Host 1 [10; 20] 0] /\ visible A ws 1 10 = false /\ visible A ws 1 20 = false.
Proof. intros A ws. repeat split; reflexivity. Qed.

(* With the repaired policy, 20 takes the tab of 10: the host window has the
   one tab 20, visible, and 10 is in no host window. *)
Example swallower_takes_tab :
  let A := swallow_attrs A0 10 20 in
  let ws := swallow_world repaired ws0 10 20 in
  ws = [Host 1 [20] 0] /\ visible A ws 1 20 = true /\
  shows_in_host ws 10 = true /\ visible A ws 1 10 = false.
Proof. intros A ws. repeat split; reflexivity. Qed.

(* After the end of the swallow, 10 is a tab after 20, not swallowed, and
   20 stays the active tab. *)
Example terminal_back_after_unswallow :
  let A := unswallow_attrs (swallow_attrs A0 10 20) 10 20 in
  let ws := unswallow_world repaired (swallow_world repaired ws0 10 20) 10 20 in
  ws = [Host 1 [20; 10] 0] /\ visible A ws 1 20 = true /\
  swallowed (A 10) = false /\ wtag (A 10) = 1.
Proof. intros A ws. repeat split; reflexivity. Qed.

(* The edges of the active index after a leave (the rule of
   proofs/host-tabs, borrowed here): the first of three tabs leaves while
   the last is active, the active middle tab, the active last tab, the only
   tab. *)
Example removal_edges :
  active_after_removal 2 0 3 = Some 1 /\
  active_after_removal 1 1 3 = Some 1 /\
  active_after_removal 2 2 3 = Some 1 /\
  active_after_removal 0 0 1 = None.
Proof. repeat split. Qed.

(* With the repaired policy, the sticky window 11 that stops being sticky
   gets a host window of its own, with its tags and its one tab active; the
   other host window stays. *)
Example own_host_after_unsticky :
  let A := sticky_attrs A0 11 true in
  let ws := make_sticky_world repaired ws1 11 in
  unmake_sticky_world repaired A ws 11 = [Host 1 [10] 0; Host 1 [11] 0] /\
  visible (sticky_attrs A 11 false) (unmake_sticky_world repaired A ws 11) 1 11 = true.
Proof. intros A ws. split; reflexivity. Qed.
