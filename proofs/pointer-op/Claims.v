(* What holds with the repaired policy: FEATURES.md DR7. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From PointerOp Require Import Model.

Lemma has_in : forall w l, has w l = true <-> In w l.
Proof.
  intros; unfold has. rewrite existsb_exists. split.
  - intros [x [Hx E]]. apply Nat.eqb_eq in E. now subst.
  - intro H. exists w. split; auto. apply Nat.eqb_refl.
Qed.

Lemma in_without : forall w v l, In v (without w l) <-> In v l /\ v <> w.
Proof.
  intros; unfold without. rewrite filter_In, negb_true_iff, Nat.eqb_neq. tauto.
Qed.

(* DR7: an event of the operation never finds a window without one: with the
   invariant, op_delta acts or changes nothing. *)
Theorem delta_safe : forall s, inv s -> delta repaired s <> Crash.
Proof.
  intros s Hinv. unfold delta, target, repaired; simpl.
  destruct (negb (running s)); [discriminate|].
  destruct (owner s) as [w|] eqn:E; [|discriminate].
  rewrite (proj2 (has_in _ _) (Hinv w E)). discriminate.
Qed.

(* The invariant holds at the start and through every event. *)
Theorem start_state_inv : forall ws f, inv (start_state ws f).
Proof. intros ws f w H. discriminate. Qed.

Theorem start_inv : forall s w, inv s -> inv (start s w).
Proof.
  intros s w Hinv v. unfold start. destruct (running s); [apply Hinv|].
  simpl. intro H. injection H as <-. now left.
Qed.

Theorem release_inv : forall s, inv s -> inv (release repaired s).
Proof.
  intros s Hinv v. unfold release, target, repaired; simpl.
  destruct (negb (running s)); [apply Hinv|].
  destruct (owner s) as [w|] eqn:E; [|apply Hinv].
  destruct (has w (ops s)); simpl; [|apply Hinv]. intro H. apply Hinv. now rewrite E.
Qed.

Theorem close_inv : forall s w, inv s -> inv (close repaired s w).
Proof.
  intros s w Hinv v. unfold close, repaired; simpl.
  destruct (owner s) as [o|] eqn:E; simpl.
  - destruct (o =? w) eqn:Eo; simpl; [discriminate|].
    intro H. injection H as <-. apply Nat.eqb_neq in Eo.
    apply in_without. split; [|exact Eo]. apply Hinv. exact E.
  - discriminate.
Qed.

Theorem refocus_inv : forall s v, inv s -> inv (refocus s v).
Proof. intros s v Hinv w. unfold refocus; simpl. apply Hinv. Qed.

Theorem manage_inv : forall s, inv s -> inv (manage s).
Proof.
  intros s Hinv v. unfold manage.
  destruct (stopping s); simpl; [discriminate|].
  destruct (ending s); simpl; apply Hinv.
Qed.

(* DR7: the close of the window of the operation cancels it: no window owns
   it, and the next manage sequence ends it with river. *)
Theorem close_cancels : forall s w,
  owner s = Some w ->
  owner (close repaired s w) = None /\ ending (close repaired s w) = true /\
  running (manage (close repaired s w)) = false.
Proof.
  intros s w E. unfold close, repaired; simpl. rewrite E; simpl. rewrite Nat.eqb_refl; simpl.
  rewrite orb_true_r. repeat split.
  unfold manage; simpl. destruct (eq_opt (stopping s) w); [reflexivity|].
  destruct (stopping s); reflexivity.
Qed.

(* DR7: a change of the focus does not change the window of the operation. *)
Theorem refocus_keeps_owner : forall s v, owner (refocus s v) = owner s.
Proof. reflexivity. Qed.

(* DR7: a second operation does not start while one runs. *)
Theorem start_busy : forall s w, running s = true -> start s w = s.
Proof. intros s w H. unfold start. now rewrite H. Qed.

(* The normal end: the release gives the window a .stop, and the manage
   sequence ends the operation. *)
Theorem release_ends : forall s w,
  running s = true -> owner s = Some w -> inv s ->
  let s' := manage (release repaired s) in
  running s' = false /\ owner s' = None /\ ~ In w (ops s').
Proof.
  intros s w Hr E Hinv. unfold release, target, repaired; simpl. rewrite Hr, E; simpl.
  rewrite (proj2 (has_in _ _) (Hinv w E)). unfold manage; simpl.
  repeat split. rewrite in_without. tauto.
Qed.
