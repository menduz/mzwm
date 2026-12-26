(* What holds with the repaired policy: FEATURES.md HW1, HW2, HW11, TG10. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia Permutation.
Import ListNotations.
From Visibility Require Import Model.

(* HW1: a window is in a host window exactly when it has server side
   decorations, is in a sandbox or on the host, has no warning and is not
   sticky. *)
Theorem hosted_iff : forall w,
  hosted repaired w = true <->
  ssd w = true /\ (sandbox w = true \/ on_host w = true) /\ warning w = false /\ sticky w = false.
Proof.
  intros [t s sw d b oh wa]; unfold hosted, repaired; simpl.
  rewrite !andb_true_iff, orb_true_iff, !negb_true_iff. tauto.
Qed.

(* HW1: a window of the host is in a host window exactly when a window of a
   sandbox with the same other attributes is. *)
Theorem host_as_sandbox : forall t s sw d wa,
  hosted repaired (Win t s sw d false true wa) = hosted repaired (Win t s sw d true false wa).
Proof. reflexivity. Qed.

(* HW1: a window of the host with server side decorations, no warning and
   not sticky is in a host window; without the host, a window in no
   sandbox is in none. *)
Theorem host_hosted : forall w,
  ssd w = true -> on_host w = true -> warning w = false -> sticky w = false ->
  hosted repaired w = true.
Proof.
  intros [t s sw d b oh wa] H1 H2 H3 H4; simpl in *; subst.
  unfold hosted, repaired; simpl. now rewrite orb_true_r.
Qed.

Theorem no_sandbox_no_host : forall w,
  sandbox w = false -> on_host w = false -> hosted repaired w = false.
Proof.
  intros [t s sw d b oh wa] H1 H2; simpl in *; subst.
  unfold hosted, repaired; simpl. now rewrite andb_false_r.
Qed.

Lemma update_same : forall A w f, update A w f w = f (A w).
Proof. intros; unfold update; now rewrite Nat.eqb_refl. Qed.

Lemma update_other : forall A w f x, x <> w -> update A w f x = A x.
Proof. intros A w f x H; unfold update. apply Nat.eqb_neq in H. now rewrite H. Qed.

Lemma index_of_none : forall w l, index_of w l = None <-> ~ In w l.
Proof.
  induction l as [|x r IH]; simpl; [tauto|].
  destruct (x =? w) eqn:E; [apply Nat.eqb_eq in E|apply Nat.eqb_neq in E].
  - split; [discriminate|]. intro H. exfalso. apply H. left. assumption.
  - destruct (index_of w r) eqn:E2; simpl.
    + split; [discriminate|]. intro H. exfalso. apply H. right.
      destruct (in_dec Nat.eq_dec w r) as [Hin|Hn]; [auto|]. apply IH in Hn. discriminate.
    + split; [|auto]. intros _ [Hx|Hr]; [congruence|].
      assert (Hn : ~ In w r) by (apply IH; reflexivity). contradiction.
Qed.

Lemma index_of_some : forall w l i, index_of w l = Some i -> i < length l /\ nth i l 0 = w.
Proof.
  induction l as [|x r IH]; simpl; intros i H; [discriminate|].
  destruct (x =? w) eqn:E.
  - injection H as <-. apply Nat.eqb_eq in E. simpl; split; [lia|auto].
  - destruct (index_of w r) eqn:E2; [|discriminate]. injection H as <-.
    destruct (IH _ eq_refl). simpl; split; [lia|auto].
Qed.

Lemma index_of_in : forall w l i, index_of w l = Some i -> In w l.
Proof.
  intros w l i H. destruct (index_of_some _ _ _ H) as [Hi Hw].
  rewrite <- Hw. apply nth_In. exact Hi.
Qed.

Lemma has_in : forall w h, has w h = true <-> In w (items h).
Proof.
  intros; unfold has. rewrite existsb_exists. split.
  - intros [x [Hx E]]. apply Nat.eqb_eq in E. now subst.
  - intro H. exists w. split; auto. apply Nat.eqb_refl.
Qed.

Lemma insert_at_perm : forall (l : list nat) j x, Permutation (insert_at l j x) (x :: l).
Proof.
  intros. unfold insert_at. apply Permutation_sym.
  rewrite <- (firstn_skipn j l) at 1. apply Permutation_cons_app. reflexivity.
Qed.

Lemma in_insert_at : forall (l : list nat) i x v, In v (insert_at l i x) <-> v = x \/ In v l.
Proof.
  intros. pose proof (insert_at_perm l i x) as P. split; intro H.
  - apply (Permutation_in _ P) in H. destruct H; auto.
  - apply Permutation_sym in P. apply (Permutation_in _ P). destruct H; [left|right]; auto.
Qed.

Lemma nodup_app_disjoint : forall (l1 l2 : list nat) x,
  NoDup (l1 ++ l2) -> In x l1 -> In x l2 -> False.
Proof.
  induction l1 as [|a r IH]; simpl; intros l2 x Hnd H1 H2; [contradiction|].
  inversion Hnd as [|? ? Ha Hr]; subst.
  destruct H1 as [<-|H1].
  - apply Ha. apply in_or_app. now right.
  - eapply IH; eauto.
Qed.

(* With distinct tabs, a window is in one host window: another host window
   that has it is that one. *)
Lemma host_unique : forall ws h h' w,
  tabs_nodup ws -> In h ws -> In h' ws -> In w (items h) -> In w (items h') -> h' = h.
Proof.
  unfold tabs_nodup. induction ws as [|x r IH]; simpl;
    intros h h' w Hnd Hh Hh' Hw Hw'; [contradiction|].
  destruct Hh as [Hh|Hh]; destruct Hh' as [Hh'|Hh'].
  - congruence.
  - exfalso. subst x. eapply nodup_app_disjoint; [exact Hnd|exact Hw|].
    apply in_concat. exists (items h'). split; [now apply in_map|exact Hw'].
  - exfalso. subst x. eapply nodup_app_disjoint; [exact Hnd|exact Hw'|].
    apply in_concat. exists (items h). split; [now apply in_map|exact Hw].
  - apply (IH h h' w); auto. eapply NoDup_app_remove_l; eauto.
Qed.

(* HW2, HW11: the active tab of a host window on the current tags shows. *)
Theorem active_tab_visible : forall A ws h current,
  tabs_nodup ws -> inv A ws -> In h ws -> active h < length (items h) ->
  htag h = current ->
  visible A ws current (active_item h) = true.
Proof.
  intros A ws h current Hnd Hinv Hh Ha Ht.
  assert (Hin : In (active_item h) (items h)) by (apply nth_In; exact Ha).
  destruct (Hinv h _ Hh Hin) as [Hsw [Hst Htag]].
  unfold visible. rewrite Hsw, Htag, Ht, Nat.eqb_refl, orb_true_r. simpl.
  apply forallb_forall. intros h' Hh'.
  destruct (has (active_item h) h') eqn:E; simpl; [|reflexivity].
  apply has_in in E. rewrite (host_unique ws h h' _ Hnd Hh Hh' Hin E). apply Nat.eqb_refl.
Qed.

(* TG10 with HW1: a sticky window that is not swallowed shows on every tag. *)
Theorem sticky_shows_everywhere : forall A ws w current,
  inv A ws -> sticky (A w) = true -> swallowed (A w) = false ->
  visible A ws current w = true.
Proof.
  intros A ws w current Hinv Hst Hsw. unfold visible. rewrite Hst, Hsw. simpl.
  apply forallb_forall. intros h Hh.
  destruct (has w h) eqn:E; [|reflexivity].
  apply has_in in E. destruct (Hinv h w Hh E) as [_ [C _]]. congruence.
Qed.

(* The swallow with the repaired policy. *)
Lemma swallow_world_repaired : forall ws t m,
  swallow_world repaired ws t m = map (fun h => replace_in h t m) ws.
Proof. reflexivity. Qed.

Lemma swallow_attrs_m : forall A t m,
  m <> t -> swallow_attrs A t m m = with_tag (A m) (wtag (A t)).
Proof. intros; unfold swallow_attrs. rewrite update_same, update_other by auto. reflexivity. Qed.

Lemma swallow_attrs_other : forall A t m x,
  x <> t -> x <> m -> swallow_attrs A t m x = A x.
Proof. intros; unfold swallow_attrs. rewrite !update_other by auto. reflexivity. Qed.

Lemma index_of_replace : forall l t m i,
  ~ In m l -> index_of t l = Some i ->
  index_of m (map (fun x => if x =? t then m else x) l) = Some i.
Proof.
  induction l as [|a r IH]; simpl; intros t m i Hm Hi; [discriminate|].
  destruct (a =? t) eqn:E.
  - injection Hi as <-. simpl. now rewrite Nat.eqb_refl.
  - destruct (index_of t r) as [j|] eqn:E2; [|discriminate]. injection Hi as <-.
    simpl. assert (Ham : a <> m) by (intro; subst; apply Hm; now left).
    apply Nat.eqb_neq in Ham. rewrite Ham.
    rewrite (IH t m j); [reflexivity| intro; apply Hm; now right | exact E2].
Qed.

Lemma replace_no_t : forall l t m,
  m <> t -> existsb (Nat.eqb t) (map (fun x => if x =? t then m else x) l) = false.
Proof.
  induction l as [|a r IH]; simpl; intros t m Hm; [reflexivity|].
  rewrite IH by auto. rewrite orb_false_r.
  destruct (a =? t) eqn:E.
  - apply Nat.eqb_neq. intro H. apply Hm. now symmetry.
  - rewrite Nat.eqb_sym. exact E.
Qed.

(* HW11: the swallower takes the tab of the terminal, at its index, as the
   active tab; the terminal is no tab of that host window. *)
Theorem swallow_replaces : forall ws t m h i,
  In h ws -> index_of t (items h) = Some i -> ~ In m (items h) -> m <> t ->
  In (replace_in h t m) (swallow_world repaired ws t m) /\
  htag (replace_in h t m) = htag h /\
  index_of m (items (replace_in h t m)) = Some i /\
  has t (replace_in h t m) = false /\
  active (replace_in h t m) = i.
Proof.
  intros ws t m h i Hh Hi Hm Hmt. rewrite swallow_world_repaired.
  unfold replace_in; rewrite Hi; simpl. repeat split.
  - apply in_map_iff. exists h. unfold replace_in. rewrite Hi. auto.
  - now apply index_of_replace.
  - unfold has; simpl. now apply replace_no_t.
Qed.

(* HW11: the repaired swallow keeps the invariant. m is a new window. *)
Theorem swallow_keeps_inv : forall A ws t m,
  inv A ws -> m <> t -> sticky (A m) = false -> swallowed (A m) = false ->
  (forall h, In h ws -> ~ In m (items h)) ->
  inv (swallow_attrs A t m) (swallow_world repaired ws t m).
Proof.
  intros A ws t m Hinv Hmt Hst Hsw Hfresh h' w' Hh' Hw'.
  rewrite swallow_world_repaired in Hh'. apply in_map_iff in Hh' as [h [<- Hh]].
  unfold replace_in in *. destruct (index_of t (items h)) as [i|] eqn:E;
    try rewrite E in Hw'; simpl in Hw' |- *.
  - apply in_map_iff in Hw' as [x [Hx Hxin]].
    destruct (x =? t) eqn:Ex; try rewrite Ex in Hx; cbn in Hx; subst w'.
    + apply Nat.eqb_eq in Ex; subst x.
      destruct (Hinv h t Hh Hxin) as [_ [_ Htag]].
      rewrite swallow_attrs_m by auto. simpl. repeat split; assumption.
    + apply Nat.eqb_neq in Ex.
      assert (Hxm : x <> m) by (intro; subst; now apply (Hfresh h Hh)).
      rewrite swallow_attrs_other by auto. exact (Hinv h x Hh Hxin).
  - assert (Hwt : w' <> t) by (intro; subst; apply (proj1 (index_of_none _ _) E Hw')).
    assert (Hwm : w' <> m) by (intro; subst; now apply (Hfresh h Hh)).
    rewrite swallow_attrs_other by auto. exact (Hinv h w' Hh Hw').
Qed.

(* The end of a swallow with the repaired policy. *)
Lemma unswallow_world_repaired : forall ws t m,
  unswallow_world repaired ws t m = map (fun h => insert_after_keep h m t) ws.
Proof. reflexivity. Qed.

Lemma unswallow_attrs_t : forall A t m,
  unswallow_attrs A t m t = with_tag (with_swallowed (A t) false) (wtag (A m)).
Proof. intros; unfold unswallow_attrs; now rewrite update_same. Qed.

Lemma unswallow_attrs_other : forall A t m x, x <> t -> unswallow_attrs A t m x = A x.
Proof. intros; unfold unswallow_attrs; now rewrite update_other. Qed.

(* WS11, HW11: the terminal comes back as a tab with the tags of the
   swallower, and the invariant holds. *)
Theorem unswallow_keeps_inv : forall A ws t m,
  inv A ws -> swallowed (A t) = true -> sticky (A t) = false ->
  inv (unswallow_attrs A t m) (unswallow_world repaired ws t m).
Proof.
  intros A ws t m Hinv Hsw Hst h' w' Hh' Hw'.
  rewrite unswallow_world_repaired in Hh'. apply in_map_iff in Hh' as [h [<- Hh]].
  assert (Hnt : forall v, In v (items h) -> v <> t).
  { intros v Hv ->. destruct (Hinv h t Hh Hv) as [C _]. congruence. }
  unfold insert_after_keep in *. destruct (index_of m (items h)) as [i|] eqn:E;
    try rewrite E in Hw'; simpl in Hw' |- *.
  - apply in_insert_at in Hw' as [->|Hw'].
    + destruct (Hinv h m Hh (index_of_in _ _ _ E)) as [_ [_ Htag]].
      rewrite unswallow_attrs_t. simpl. repeat split; assumption.
    + rewrite unswallow_attrs_other by (apply Hnt; assumption). exact (Hinv h w' Hh Hw').
  - rewrite unswallow_attrs_other by (apply Hnt; assumption). exact (Hinv h w' Hh Hw').
Qed.

(* The sticky state with the repaired policy. *)
Lemma make_sticky_world_repaired : forall ws w, make_sticky_world repaired ws w = leave w ws.
Proof. reflexivity. Qed.

Lemma sticky_attrs_same : forall A w b, sticky_attrs A w b w = with_sticky (A w) b.
Proof. intros; unfold sticky_attrs; now rewrite update_same. Qed.

Lemma sticky_attrs_other : forall A w b x, x <> w -> sticky_attrs A w b x = A x.
Proof. intros; unfold sticky_attrs; now rewrite update_other. Qed.

(* HW11: a window that becomes sticky leaves its host window. *)
Theorem make_sticky_keeps_inv : forall A ws w,
  inv A ws -> inv (sticky_attrs A w true) (make_sticky_world repaired ws w).
Proof.
  intros A ws w Hinv h' w' Hh' Hw'.
  rewrite make_sticky_world_repaired in Hh'. unfold leave in Hh'.
  apply in_flat_map in Hh' as [h [Hh Hh']].
  unfold leave_host in Hh'. destruct (index_of w (items h)) as [i|] eqn:E;
    try rewrite E in Hh'.
  - destruct (filter (fun x => negb (x =? w)) (items h)) as [|y l] eqn:F;
      try rewrite F in Hh'; simpl in Hh'; [contradiction|].
    destruct Hh' as [<-|[]].
    assert (Hf : In w' (filter (fun x => negb (x =? w)) (items h))) by (rewrite F; exact Hw').
    apply filter_In in Hf as [Hin Hne]. apply negb_true_iff, Nat.eqb_neq in Hne.
    rewrite sticky_attrs_other by exact Hne. simpl. exact (Hinv h w' Hh Hin).
  - simpl in Hh'. destruct Hh' as [<-|[]].
    assert (Hne : w' <> w) by (intro; subst; apply (proj1 (index_of_none _ _) E Hw')).
    rewrite sticky_attrs_other by exact Hne. exact (Hinv h w' Hh Hw').
Qed.

(* HW11: a window that stops being sticky gets a host window of its own. *)
Theorem unmake_sticky_keeps_inv : forall A ws w,
  inv A ws -> swallowed (A w) = false -> (forall h, In h ws -> ~ In w (items h)) ->
  inv (sticky_attrs A w false) (unmake_sticky_world repaired A ws w).
Proof.
  intros A ws w Hinv Hsw Hfresh h' w' Hh' Hw'.
  unfold unmake_sticky_world in Hh'.
  assert (Hold : In h' ws ->
    swallowed (sticky_attrs A w false w') = false /\
    sticky (sticky_attrs A w false w') = false /\
    wtag (sticky_attrs A w false w') = htag h').
  { intro Hin. assert (Hne : w' <> w) by (intro; subst; now apply (Hfresh h' Hin)).
    rewrite sticky_attrs_other by exact Hne. exact (Hinv h' w' Hin Hw'). }
  case_eq (hosted_not_sticky repaired && hosted repaired (sticky_attrs A w false w));
    intro C; rewrite C in Hh'.
  - apply in_app_iff in Hh' as [Hh'|[<-|[]]]; [now apply Hold|].
    simpl in Hw'. destruct Hw' as [<-|[]].
    rewrite sticky_attrs_same. simpl. repeat split; try reflexivity. exact Hsw.
  - now apply Hold.
Qed.

(* HW4: a press on a tab changes only the active tab. *)
Theorem activate_keeps_inv : forall A ws w, inv A ws -> inv A (activate ws w).
Proof.
  intros A ws w Hinv h' w' Hh' Hw'. unfold activate in Hh'.
  apply in_map_iff in Hh' as [h [<- Hh]].
  destruct (index_of w (items h)) as [i|] eqn:E; try rewrite E in Hw';
    simpl in Hw' |- *; exact (Hinv h w' Hh Hw').
Qed.
