(* What holds for the focus through the panes. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From PaneCycle Require Import Model.

Lemma nth_in : forall (ws : list nat) w, w < length ws -> In (nth w ws 1) ws.
Proof. intros. apply nth_In. assumption. Qed.

Lemma next_window_lt : forall len w f, 0 < len -> next_window len w f < len.
Proof. intros len w f H. unfold next_window. destruct f; apply Nat.mod_upper_bound; lia. Qed.

Lemma next_window_back : forall len w f, w < len ->
  next_window len (next_window len w f) (negb f) = w.
Proof.
  intros len w f H. unfold next_window. destruct f; simpl.
  - destruct (Nat.eq_dec (S w) len) as [E|E].
    + rewrite E, Nat.Div0.mod_same. simpl. rewrite Nat.mod_small; lia.
    + rewrite (Nat.mod_small (S w)) by lia.
      replace (S w + len - 1) with (w + 1 * len) by lia.
      rewrite Nat.Div0.mod_add. apply Nat.mod_small. lia.
  - destruct w as [|w].
    + simpl. rewrite (Nat.mod_small (len - 1)) by lia.
      replace (S (len - 1)) with len by lia. apply Nat.Div0.mod_same.
    + replace (S w + len - 1) with (w + 1 * len) by lia.
      rewrite Nat.Div0.mod_add. rewrite (Nat.mod_small w) by lia. apply Nat.mod_small. lia.
Qed.

(* A step keeps the focus on a place: a window that shows, and a pane of
   it (HW25). *)
Theorem cycle_valid : forall ws w p f, counts_pos ws -> valid ws w p ->
  let '(w', p') := cycle ws w p f in valid ws w' p'.
Proof.
  intros ws w p f Hc [Hw Hp]. unfold cycle, pane_step.
  destruct f.
  - destruct (p + 1 <? panes_of ws w) eqn:E.
    + apply Nat.ltb_lt in E. split; assumption.
    + assert (Hl : 0 < length ws) by lia.
      pose proof (next_window_lt _ w true Hl) as Hn. split; [assumption|].
      pose proof (Hc _ (nth_in ws _ Hn)). unfold pane_entry, panes_of in *. lia.
  - destruct p as [|p].
    + assert (Hl : 0 < length ws) by lia.
      pose proof (next_window_lt _ w false Hl) as Hn. split; [assumption|].
      pose proof (Hc _ (nth_in ws _ Hn)). unfold pane_entry, panes_of in *. lia.
    + split; [assumption | lia].
Qed.

(* The panes first: a step forward from a pane that is not the last one
   goes to the next pane of the same window, a step backward from a pane
   that is not the first one to the previous pane (HW25). *)
Theorem cycle_panes_first : forall ws w p,
  (p + 1 < panes_of ws w -> cycle ws w p true = (w, p + 1)) /\
  (0 < p -> cycle ws w p false = (w, p - 1)).
Proof.
  intros ws w p. unfold cycle, pane_step. split; intro H.
  - apply Nat.ltb_lt in H. rewrite H. reflexivity.
  - destruct p as [|p]; [lia|]. simpl. rewrite Nat.sub_0_r. reflexivity.
Qed.

(* Past the last pane forward, or the first one backward, the focus goes
   to the next or the previous window, at its first pane forward and at
   its last pane backward (HW25). *)
Theorem cycle_enters : forall ws w p,
  (p + 1 = panes_of ws w ->
     cycle ws w p true = (next_window (length ws) w true, 0)) /\
  (p = 0 -> let w' := next_window (length ws) w false in
     cycle ws w p false = (w', panes_of ws w' - 1)).
Proof.
  intros ws w p. unfold cycle, pane_step. split; intro H.
  - replace (p + 1 <? panes_of ws w) with false by (symmetry; apply Nat.ltb_ge; lia). reflexivity.
  - subst. reflexivity.
Qed.

(* A step forward then a step backward comes back, and a step backward
   then a step forward too (HW25). *)
Theorem cycle_back : forall ws w p f, counts_pos ws -> valid ws w p ->
  let '(w', p') := cycle ws w p f in cycle ws w' p' (negb f) = (w, p).
Proof.
  intros ws w p f Hc [Hw Hp]. assert (Hl : 0 < length ws) by lia.
  pose proof (next_window_back (length ws) w f Hw) as B.
  pose proof (next_window_lt _ w f Hl) as Hn.
  pose proof (Hc _ (nth_in ws _ Hn)) as Hpos.
  unfold cycle at 1, pane_step at 1. destruct f; simpl negb in *.
  - destruct (p + 1 <? panes_of ws w) eqn:E.
    + unfold cycle, pane_step. rewrite Nat.add_1_r. reflexivity.
    + apply Nat.ltb_ge in E. unfold cycle, pane_step, pane_entry. simpl.
      unfold next_window in B. rewrite B. f_equal. unfold panes_of in *. lia.
  - destruct p as [|p].
    + unfold cycle, pane_step, pane_entry. unfold panes_of in *.
      replace (nth (next_window (length ws) w false) ws 1 - 1 + 1 <?
               nth (next_window (length ws) w false) ws 1) with false
        by (symmetry; apply Nat.ltb_ge; lia).
      rewrite B. reflexivity.
    + unfold cycle, pane_step.
      replace (p + 1 <? panes_of ws w) with true by (symmetry; apply Nat.ltb_lt; lia).
      f_equal. lia.
Qed.

(* The ranks of the places. *)

Lemma before_le : forall ws w, w < length ws -> before ws w + nth w ws 1 <= total ws.
Proof.
  induction ws as [|c ws IH]; intros w H; simpl in *; [lia|].
  destruct w as [|w]; simpl; [lia|]. specialize (IH w ltac:(lia)). lia.
Qed.

Lemma before_succ : forall ws w, w < length ws -> before ws (S w) = before ws w + nth w ws 1.
Proof.
  induction ws as [|c ws IH]; intros w H; simpl in *; [lia|].
  destruct w as [|w]; simpl.
  - destruct ws; simpl; lia.
  - rewrite IH by lia. lia.
Qed.

Lemma before_length : forall ws, before ws (length ws) = total ws.
Proof. induction ws as [|c ws IH]; simpl; [reflexivity | lia]. Qed.

(* One cycle: a step forward goes from the rank r of the place to the rank
   r + 1, and from the last pane of the last window to the first pane of
   the first window. Thus the steps forward visit every pane of every
   window that shows, each once, before they come back (HW25). *)
Theorem cycle_rank : forall ws w p, counts_pos ws -> valid ws w p ->
  let '(w', p') := cycle ws w p true in rank ws w' p' = S (rank ws w p) mod total ws.
Proof.
  intros ws w p Hc [Hw Hp]. unfold cycle, pane_step, rank.
  pose proof (before_le ws w Hw) as Hle. pose proof (Hc _ (nth_in ws _ Hw)) as Hpos.
  unfold panes_of in *.
  destruct (p + 1 <? nth w ws 1) eqn:E.
  - apply Nat.ltb_lt in E. rewrite Nat.mod_small by lia. lia.
  - apply Nat.ltb_ge in E. unfold pane_entry, next_window. rewrite Nat.add_0_r.
    assert (Hp1 : p + 1 = nth w ws 1) by lia.
    destruct (Nat.eq_dec (S w) (length ws)) as [L|L].
    + rewrite L, Nat.Div0.mod_same. simpl.
      assert (T : S (before ws w + p) = total ws)
        by (rewrite <- before_length, <- L, before_succ by lia; lia).
      rewrite T, Nat.Div0.mod_same. destruct ws; reflexivity.
    + rewrite (Nat.mod_small (S w)) by lia. rewrite before_succ by lia.
      pose proof (before_le ws (S w) ltac:(lia)) as Hle2.
      pose proof (Hc _ (nth_in ws (S w) ltac:(lia))).
      rewrite before_succ in Hle2 by lia. rewrite Nat.mod_small by lia. lia.
Qed.
