(* What holds with the wanted policy: FEATURES.md WG11. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From NvmlSession Require Import Model.

Definition inv (s : state) : Prop :=
  open s = false /\ pending s <= 1 /\ loads s <= 1 /\ (lib s = Untried -> loads s = 0).

Lemma inv_start : forall a, inv (start_state a).
Proof. intro a. unfold inv; simpl; repeat split; lia. Qed.

Lemma inv_step : forall s e, inv s -> inv (step wanted s e).
Proof.
  intros [pd sh lg ls l o a n] e [Ho [Hp [Hn Hl]]]; simpl in *; subst o.
  destruct e as [en|x y z| |]; simpl.
  - unfold tick; simpl.
    destruct (negb en || negb a); [unfold inv; simpl; tauto|].
    destruct (0 <? pd) eqn:E; simpl; [unfold inv; simpl; tauto|].
    apply Nat.ltb_ge in E. unfold inv; simpl; repeat split; auto; lia.
  - unfold reading; simpl. destruct pd as [|k]; [unfold inv; simpl; tauto|].
    unfold run, finish; simpl.
    destruct l; simpl;
      [destruct x; simpl; destruct y; simpl; destruct z; simpl;
       try destruct lg as [d|]; unfold inv; simpl; repeat split;
       try lia; try discriminate; rewrite ?Hl by reflexivity; lia
      |destruct y; destruct z; try destruct lg as [d|];
       unfold inv; simpl; repeat split; try lia; discriminate
      |unfold inv; simpl; try destruct lg as [d|]; repeat split; try lia; discriminate].
  - unfold inv; simpl; tauto.
  - unfold inv; simpl; tauto.
Qed.

Lemma reachable_inv : forall s, reachable wanted s -> inv s.
Proof.
  intros s H; induction H; [apply inv_start | now apply inv_step].
Qed.

(* WG11: kwm closes NVML at the end of each reading: between two events,
   NVML is never open in kwm. *)
Theorem closed : forall s, reachable wanted s -> open s = false.
Proof. intros s H. apply (reachable_inv s H). Qed.

(* WG11: the widget keeps no GPU awake: when no other program uses it, the
   driver can put it in runtime D3. *)
Theorem sleeps : forall s, reachable wanted s -> awake (sleep s) = false.
Proof. intros s H. simpl. now apply closed. Qed.

(* WG11: without the option, or while the GPUs sleep, an update asks for
   no reading and the widget shows no GPUs. *)
Theorem no_reading_asleep : forall s en,
  en = false \/ awake s = false ->
  pending (tick wanted s en) = pending s /\ shown (tick wanted s en) = false.
Proof.
  intros s en [-> | H]; unfold tick; simpl; [auto|].
  rewrite H, orb_true_r. auto.
Qed.

(* WG11: one reading at a time. *)
Theorem one_at_a_time_holds : forall s, reachable wanted s -> pending s <= 1.
Proof. intros s H. apply (reachable_inv s H). Qed.

(* WG11: kwm loads the library one time. *)
Theorem loads_once : forall s, reachable wanted s -> loads s <= 1.
Proof. intros s H. apply (reachable_inv s H). Qed.

(* WG11: after a reading, the widget shows the GPUs only when the reading
   succeeded. *)
Theorem shown_iff_ok : forall s x y z, 0 < pending s ->
  shown (reading wanted s x y z) =
  match the_outcome wanted s x y z with Ok => true | Failed _ => false end.
Proof.
  intros s x y z H. unfold reading, the_outcome.
  destruct (pending s) as [|k]; [lia|].
  destruct (run wanted s x y z) as [[[l n] o] out]. destruct out; reflexivity.
Qed.

(* WG11: an error gives no readings until a reading succeeds: with the
   library and the driver, the next update shows the GPUs again, whatever
   failed before. *)
Theorem recovers : forall s x, reachable wanted s -> awake s = true ->
  (lib s = Loaded \/ (lib s = Untried /\ x = true)) ->
  shown (reading wanted (tick wanted s true) x true true) = true.
Proof.
  intros s x R A L. destruct (reachable_inv s R) as [Ho [Hp _]].
  destruct s as [pd sh lg ls l o a n]; simpl in *; subst.
  unfold tick; simpl.
  destruct pd as [|[|k]]; simpl; [| |lia];
    destruct L as [-> | [-> ->]]; reflexivity.
Qed.

(* WG11: kwm logs a cause one time: the same cause again adds no line to
   the log. *)
Theorem logs_once : forall s x y z d, 0 < pending s -> logged s = Some d ->
  the_outcome wanted s x y z = Failed d -> logs (reading wanted s x y z) = logs s.
Proof.
  intros s x y z d H L O. unfold reading, the_outcome in *.
  destruct (pending s) as [|k]; [lia|].
  destruct (run wanted s x y z) as [[[l n] o] out]. subst out. simpl.
  rewrite L. destruct d; reflexivity.
Qed.

(* WG11: a cause that kwm did not log last gives a line. *)
Theorem logs_new : forall s x y z d, 0 < pending s -> logged s <> Some d ->
  the_outcome wanted s x y z = Failed d -> logs (reading wanted s x y z) = d :: logs s.
Proof.
  intros s x y z d H L O. unfold reading, the_outcome in *.
  destruct (pending s) as [|k]; [lia|].
  destruct (run wanted s x y z) as [[[l n] o] out]. subst out. simpl.
  destruct (logged s) as [e|]; [|reflexivity].
  destruct d, e; simpl; try reflexivity; congruence.
Qed.

(* WG11: a reading that succeeds clears the last cause: the next error is
   logged again. *)
Theorem ok_clears : forall s x y z, 0 < pending s ->
  the_outcome wanted s x y z = Ok -> logged (reading wanted s x y z) = None.
Proof.
  intros s x y z H O. unfold reading, the_outcome in *.
  destruct (pending s) as [|k]; [lia|].
  destruct (run wanted s x y z) as [[[l n] o] out]. now subst out.
Qed.
