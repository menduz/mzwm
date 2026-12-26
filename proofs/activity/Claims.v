(* What holds for the activity of the windows, with the decisions of the
   code (Shipped.v). *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
From Activity Require Import Model Shipped.

(* AC3: a request with a token of kwm presents the window. *)
Theorem own_token_presents : forall focused, shipped_on_activation true focused = present.
Proof. reflexivity. Qed.

(* AC4: another token makes a window without the focus want attention, and
   does nothing to the window with the focus. *)
Theorem other_token_attention : forall focused,
  shipped_on_activation false focused = if focused then none else attention.
Proof. intros []; reflexivity. Qed.

(* AC6: a window is busy exactly while it holds an idle inhibitor or a lock. *)
Theorem busy_iff : forall s, shipped_busy s = true <-> idle s = true \/ locks s > 0.
Proof.
  intros [i l a]; unfold shipped_busy; simpl.
  rewrite orb_true_iff, Nat.ltb_lt. tauto.
Qed.

(* AC7: the focus ends the activity. *)
Theorem focus_ends_activity : forall s, activity (shipped_step s e_focus true) = false.
Proof.
  intros [i l a]. unfold shipped_step, step, apply_event, shipped, shipped_busy; simpl.
  destruct (i || (0 <? l)); reflexivity.
Qed.

(* AC7: a window with the focus never gets activity. *)
Theorem focused_no_activity : forall s e,
  activity s = false -> activity (shipped_step s e true) = false.
Proof.
  intros [i l a] e H; simpl in H; subst a.
  unfold shipped_step, step, apply_event, shipped, shipped_busy, with_activity.
  destruct e; simpl; repeat (destruct (_ || _)); simpl; reflexivity.
Qed.

(* AC7: without the focus, an attention or a notification is activity. *)
Theorem unfocused_attention : forall s,
  activity (shipped_step s e_attention false) = true /\
  activity (shipped_step s e_notification false) = true.
Proof.
  intros [i l a]. unfold shipped_step, step, apply_event, shipped, shipped_busy, with_activity; simpl.
  destruct (i || (0 <? l)); split; reflexivity.
Qed.

(* AC7: without the focus, the end of the busy state is activity. *)
Lemma busy_with_activity : forall n x, shipped_busy (with_activity n x) = shipped_busy n.
Proof. intros [i l a] x; reflexivity. Qed.

Theorem busy_end_activity : forall s e,
  shipped_busy s = true -> shipped_busy (shipped_step s e false) = false ->
  activity (shipped_step s e false) = true.
Proof.
  intros s e Hb Hn. unfold shipped_step, step in *. rewrite Hb in *. simpl in *.
  destruct (shipped_busy (apply_event shipped s e false)) eqn:E; simpl in *.
  - congruence.
  - reflexivity.
Qed.

(* AC6: the events that are not of an inhibitor or a lock keep the busy
   state. *)
Theorem other_events_keep_busy : forall s f,
  shipped_busy (shipped_step s e_attention f) = shipped_busy s /\
  shipped_busy (shipped_step s e_notification f) = shipped_busy s /\
  shipped_busy (shipped_step s e_focus f) = shipped_busy s.
Proof.
  intros s f. unfold shipped_step, step.
  repeat split; (destruct (shipped_busy s && _ && _); [rewrite busy_with_activity|]; destruct s, f; reflexivity).
Qed.

(* AC6: k locks that start and end leave the busy state of the idle
   inhibitors. *)
Lemma step_lock : forall s f,
  locks (shipped_step s e_lock_start f) = S (locks s) /\ idle (shipped_step s e_lock_start f) = idle s /\
  locks (shipped_step s e_lock_end f) = pred (locks s) /\ idle (shipped_step s e_lock_end f) = idle s.
Proof.
  intros s f. unfold shipped_step, step.
  repeat split; (destruct (shipped_busy s && _ && _); destruct s; reflexivity).
Qed.

Lemma repeat_lock_start : forall k s,
  locks (repeat_step shipped shipped_busy e_lock_start k s) = locks s + k /\
  idle (repeat_step shipped shipped_busy e_lock_start k s) = idle s.
Proof.
  induction k as [|k IH]; intros s; simpl; [split; [lia | reflexivity]|].
  destruct (IH (step shipped shipped_busy s e_lock_start false)) as [H1 H2].
  destruct (step_lock s false) as [L [I _]]. unfold shipped_step in L, I.
  rewrite H1, H2, L, I. split; [lia | reflexivity].
Qed.

Lemma repeat_lock_end : forall k s,
  locks (repeat_step shipped shipped_busy e_lock_end k s) = locks s - k /\
  idle (repeat_step shipped shipped_busy e_lock_end k s) = idle s.
Proof.
  induction k as [|k IH]; intros s; simpl; [split; [lia | reflexivity]|].
  destruct (IH (step shipped shipped_busy s e_lock_end false)) as [H1 H2].
  destruct (step_lock s false) as [_ [_ [L I]]]. unfold shipped_step in L, I.
  rewrite H1, H2, L, I. split; [lia | reflexivity].
Qed.

Theorem locks_balance : forall k s,
  locks s = 0 ->
  shipped_busy (repeat_step shipped shipped_busy e_lock_end k
                 (repeat_step shipped shipped_busy e_lock_start k s)) = idle s.
Proof.
  intros k s H0.
  destruct (repeat_lock_start k s) as [L1 I1].
  destruct (repeat_lock_end k (repeat_step shipped shipped_busy e_lock_start k s)) as [L2 I2].
  set (t := repeat_step shipped shipped_busy e_lock_end k (repeat_step shipped shipped_busy e_lock_start k s)) in *.
  destruct t as [i l a] eqn:T. simpl in L2, I2 |- *.
  rewrite L1, H0 in L2. replace (0 + k - k) with 0 in L2 by lia. subst l.
  rewrite I2, I1. destruct (idle s); reflexivity.
Qed.
