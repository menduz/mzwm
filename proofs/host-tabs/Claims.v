(* What holds for the tabs of the host windows. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia Permutation.
Import ListNotations.
From HostTabs Require Import Model.

(* tabs.hosted: a window with server side decorations in a sandbox or on
   the host, without a warning, tiled or floating, and no other window
   (HW1). *)
Theorem hosted_iff : forall c,
  hosted c = true <-> ssd c = true /\ (sandbox c = true \/ on_host c = true) /\ warning c = false.
Proof.
  intros [s b oh w]; unfold hosted; simpl.
  rewrite !andb_true_iff, orb_true_iff, negb_true_iff. tauto.
Qed.

(* HW1: a window of the host is in a host window exactly when a window of a
   sandbox with the same decorations and warning is. *)
Theorem hosted_host_as_sandbox : forall s w,
  hosted (Candidate s false true w) = hosted (Candidate s true false w).
Proof. reflexivity. Qed.

Theorem can_merge_iff : forall a b, can_merge a b = true <-> a = b.
Proof. intros; unfold can_merge; apply Nat.eqb_eq. Qed.

(* The removal of a tab keeps the active tab in range, and the host window
   goes only with its last tab. *)
Theorem removal_in_range : forall active index len a,
  active < len -> index < len ->
  active_after_removal active index len = Some a -> a < len - 1.
Proof.
  unfold active_after_removal; intros active index len a Ha Hi H.
  destruct (len =? 1) eqn:E1; [discriminate|]. apply Nat.eqb_neq in E1.
  destruct (active <? index) eqn:E2.
  - apply Nat.ltb_lt in E2. injection H as <-. lia.
  - apply Nat.ltb_ge in E2. destruct (active =? index) eqn:E3.
    + injection H as <-. lia.
    + apply Nat.eqb_neq in E3. injection H as <-. lia.
Qed.

Theorem removal_empties_only_last : forall active index len,
  active < len -> index < len ->
  active_after_removal active index len = None <-> len = 1.
Proof.
  unfold active_after_removal; intros active index len Ha Hi. split; intro H.
  - destruct (len =? 1) eqn:E; [now apply Nat.eqb_eq|].
    destruct (active <? index); [discriminate|]. destruct (active =? index); discriminate.
  - subst. reflexivity.
Qed.

(* The active tab closes: the next tab shows, and the last tab stays last. *)
Theorem removal_of_active : forall i len,
  i < len -> 1 < len ->
  active_after_removal i i len = Some (if i <? len - 1 then i else len - 2).
Proof.
  unfold active_after_removal; intros i len Hi Hl.
  destruct (len =? 1) eqn:E; [apply Nat.eqb_eq in E; lia|].
  rewrite Nat.ltb_irrefl, Nat.eqb_refl. f_equal.
  destruct (i <? len - 1) eqn:E2; [apply Nat.ltb_lt in E2 | apply Nat.ltb_ge in E2]; lia.
Qed.

Lemma nth_firstn_lt : forall (l : list nat) i j d,
  j < i -> i <= length l -> nth j (firstn i l) d = nth j l d.
Proof.
  intros. rewrite <- (firstn_skipn i l) at 2. rewrite app_nth1; [reflexivity|].
  rewrite length_firstn. lia.
Qed.

Lemma nth_remove_at_before : forall (l : list nat) i j d,
  j < i -> i <= length l -> nth j (remove_at l i) d = nth j l d.
Proof.
  unfold remove_at; intros. rewrite app_nth1.
  - now apply nth_firstn_lt.
  - rewrite length_firstn. lia.
Qed.

Lemma nth_remove_at_after : forall (l : list nat) i j d,
  i < j -> j < length l -> nth (j - 1) (remove_at l i) d = nth j l d.
Proof.
  unfold remove_at; intros l i j d Hij Hj.
  rewrite app_nth2 by (rewrite length_firstn; lia).
  rewrite length_firstn, nth_skipn. f_equal. lia.
Qed.

(* Another tab closes: the active window stays. *)
Theorem removal_keeps_window : forall t i,
  i < length (items t) -> active t < length (items t) -> active t <> i ->
  nth (active (remove t i)) (items (remove t i)) 0 = nth (active t) (items t) 0.
Proof.
  intros [l a] i Hi Ha Hne; simpl in *. unfold remove, active_after_removal; simpl.
  destruct (length l =? 1) eqn:E1; [apply Nat.eqb_eq in E1; lia|].
  destruct (a <? i) eqn:E2.
  - apply Nat.ltb_lt in E2. cbn. apply nth_remove_at_before; lia.
  - apply Nat.ltb_ge in E2. destruct (a =? i) eqn:E3; [apply Nat.eqb_eq in E3; lia|].
    cbn. apply nth_remove_at_after; lia.
Qed.

(* A new tab is the active one, in the gap it was dropped in, at most at
   the end. *)
Theorem insert_active : forall t x i,
  let j := Nat.min i (length (items t)) in
  active (insert t x i) = j /\ nth j (items (insert t x i)) 0 = x /\
  length (items (insert t x i)) = S (length (items t)).
Proof.
  intros [l a] x i; simpl in *; unfold insert, insert_at; simpl.
  set (j := Nat.min i (length l)).
  assert (Hj : j <= length l) by (unfold j; lia).
  repeat split.
  - rewrite app_nth2 by (rewrite length_firstn; lia).
    rewrite length_firstn, Nat.min_l, Nat.sub_diag by lia. reflexivity.
  - rewrite length_app, length_firstn; simpl. rewrite length_skipn. lia.
Qed.

(* The drop at the gap before or after a tab leaves it in place. *)
Theorem move_to_own_gap : forall t from,
  from < length (items t) ->
  items (move t from from) = items t /\ items (move t from (S from)) = items t /\
  active (move t from from) = from.
Proof.
  intros t from Hf. unfold move, moved_index.
  assert (E1 : (from =? from) || (from =? from + 1) = true) by (rewrite Nat.eqb_refl; reflexivity).
  assert (E2 : (S from =? from) || (S from =? from + 1) = true)
    by (rewrite Nat.add_1_r, Nat.eqb_refl, orb_true_r; reflexivity).
  rewrite E1, E2. auto.
Qed.

Lemma remove_at_perm : forall (l : list nat) i,
  i < length l -> Permutation l (nth i l 0 :: remove_at l i).
Proof.
  intros l i Hi. unfold remove_at.
  rewrite <- (firstn_skipn i l) at 1.
  destruct (skipn i l) as [|y r] eqn:E.
  - exfalso. apply (f_equal (@length nat)) in E. rewrite length_skipn in E. simpl in E. lia.
  - assert (Hy : nth i l 0 = y).
    { rewrite <- (firstn_skipn i l) at 1. rewrite app_nth2 by (rewrite length_firstn; lia).
      rewrite length_firstn, Nat.min_l, Nat.sub_diag by lia. now rewrite E. }
    rewrite Hy. replace (skipn (S i) l) with r.
    + apply Permutation_sym, Permutation_cons_app. reflexivity.
    + change (S i) with (1 + i). rewrite <- skipn_skipn, E. reflexivity.
Qed.

Lemma insert_at_perm : forall (l : list nat) j x, Permutation (insert_at l j x) (x :: l).
Proof.
  intros. unfold insert_at. apply Permutation_sym.
  rewrite <- (firstn_skipn j l) at 1. apply Permutation_cons_app. reflexivity.
Qed.

(* A move keeps the tabs (a permutation), and the moved tab is the active
   one, at the index that moved_index gives. *)
Theorem move_keeps_tabs : forall t from to,
  from < length (items t) -> to <= length (items t) ->
  Permutation (items (move t from to)) (items t) /\
  nth (active (move t from to)) (items (move t from to)) 0 = nth from (items t) 0.
Proof.
  intros [l a] from to Hf Ht; simpl in *; unfold move; simpl.
  destruct (moved_index from to (length l)) as [i|] eqn:E; simpl;
    [|split; [apply Permutation_refl|reflexivity]].
  assert (Hi : i <= length l - 1).
  { unfold moved_index in E. destruct ((to =? from) || (to =? from + 1)); [discriminate|].
    destruct (from <? to) eqn:E2; injection E as <-;
      [apply Nat.ltb_lt in E2 | apply Nat.ltb_ge in E2]; lia. }
  assert (Hlen : length (remove_at l from) = length l - 1).
  { unfold remove_at. rewrite length_app, length_firstn, length_skipn. lia. }
  split.
  - eapply Permutation_trans; [apply insert_at_perm|].
    apply Permutation_sym, remove_at_perm; lia.
  - unfold insert_at. rewrite app_nth2 by (rewrite length_firstn; lia).
    rewrite length_firstn, Nat.min_l, Nat.sub_diag by lia. reflexivity.
Qed.

Theorem moved_index_cases : forall from to len,
  moved_index from to len = None <-> to = from \/ to = from + 1.
Proof.
  unfold moved_index; intros. destruct ((to =? from) || (to =? from + 1)) eqn:E.
  - apply orb_true_iff in E. rewrite !Nat.eqb_eq in E. tauto.
  - apply orb_false_iff in E. rewrite !Nat.eqb_neq in E.
    destruct (from <? to); split; intro H; try discriminate; lia.
Qed.

Theorem step_in_range : forall t k,
  0 < length (items t) -> step_forward t k < length (items t).
Proof. intros; unfold step_forward. apply Nat.mod_upper_bound. lia. Qed.

(* The world: a window is in at most one host window. *)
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

Lemma has_in : forall w h, has w h = true <-> In w (items (tb h)).
Proof.
  intros; unfold has. rewrite existsb_exists. split.
  - intros [x [Hx E]]. apply Nat.eqb_eq in E. now subst.
  - intro H. exists w. split; auto. apply Nat.eqb_refl.
Qed.

Lemma index_of_some : forall w l i, index_of w l = Some i -> i < length l /\ nth i l 0 = w.
Proof.
  induction l as [|x r IH]; simpl; intros i H; [discriminate|].
  destruct (x =? w) eqn:E.
  - injection H as <-. apply Nat.eqb_eq in E. simpl; split; [lia|auto].
  - destruct (index_of w r) eqn:E2; [|discriminate]. injection H as <-.
    destruct (IH _ eq_refl). simpl; split; [lia|auto].
Qed.

Lemma in_remove_at : forall (l : list nat) i v, i < length l -> In v (remove_at l i) -> In v l.
Proof.
  intros l i v Hi Hv. pose proof (remove_at_perm l i Hi) as P.
  apply Permutation_sym in P. apply (Permutation_in _ P). now right.
Qed.

Lemma remove_at_nodup_out : forall (l : list nat) i,
  NoDup l -> i < length l -> ~ In (nth i l 0) (remove_at l i).
Proof.
  intros l i Hnd Hi Hin.
  pose proof (remove_at_perm l i Hi) as P.
  apply (Permutation_NoDup P) in Hnd. inversion Hnd; contradiction.
Qed.

(* leave_host of a host window without duplicate tabs: the window is out,
   the other windows stay. *)
Lemma leave_host_out : forall w h h',
  NoDup (items (tb h)) -> In h' (leave_host w h) -> has w h' = false.
Proof.
  intros w h h' Hnd Hin. unfold leave_host in Hin.
  destruct (index_of w (items (tb h))) as [i|] eqn:E.
  - destruct (index_of_some _ _ _ E) as [Hi Hw].
    destruct (length (items (remove (tb h) i)) =? 0); [contradiction|].
    destruct Hin as [<-|[]]. unfold remove; simpl.
    apply not_true_is_false. rewrite has_in; simpl. rewrite <- Hw.
    now apply remove_at_nodup_out.
  - destruct Hin as [<-|[]]. apply not_true_is_false. rewrite has_in.
    now apply index_of_none.
Qed.

Lemma leave_host_other : forall w v h h',
  v <> w -> In h' (leave_host w h) -> has v h' = has v h.
Proof.
  intros w v h h' Hne Hin. unfold leave_host in Hin.
  destruct (index_of w (items (tb h))) as [i|] eqn:E.
  - destruct (index_of_some _ _ _ E) as [Hi Hw].
    destruct (length (items (remove (tb h) i)) =? 0); [contradiction|].
    destruct Hin as [<-|[]]. unfold remove; simpl.
    apply eq_true_iff_eq. rewrite !has_in; simpl. split.
    + now apply in_remove_at.
    + intro Hv. pose proof (remove_at_perm _ _ Hi) as P.
      apply (Permutation_in _ P) in Hv as [Hv|Hv]; [|auto]. subst. contradiction.
  - destruct Hin as [<-|[]]. reflexivity.
Qed.

(* The host window keeps its identity and its tags through leave_host. *)
Lemma leave_host_same : forall w h h',
  In h' (leave_host w h) -> hid h' = hid h /\ htag h' = htag h.
Proof.
  intros w h h' Hin. unfold leave_host in Hin.
  destruct (index_of w (items (tb h))) as [i|];
    [destruct (length (items (remove (tb h) i)) =? 0); [contradiction|]|];
    destruct Hin as [<-|[]]; auto.
Qed.

Definition nodup_tabs (ws : world) : Prop := Forall (fun h => NoDup (items (tb h))) ws.

Lemma filter_has_nil : forall (f : host -> bool) l,
  (forall h, In h l -> f h = false) -> filter f l = [].
Proof.
  induction l as [|x r IH]; intros H; simpl; [reflexivity|].
  rewrite H by (left; reflexivity). apply IH. intros; apply H; now right.
Qed.

(* leave takes the window out of every host window. *)
Theorem leave_all : forall w ws, nodup_tabs ws -> hosts_of w (leave w ws) = 0.
Proof.
  unfold hosts_of, leave; intros w ws Hnd.
  rewrite filter_has_nil; [reflexivity|].
  intros h' Hin. apply in_flat_map in Hin as [h [Hh Hh']].
  eapply leave_host_out; [|eauto]. eapply Forall_forall in Hnd; eauto.
Qed.

(* leave keeps the host windows of the other windows. *)
Theorem leave_others : forall w v ws,
  v <> w -> hosts_of v (leave w ws) = hosts_of v ws.
Proof.
  unfold hosts_of, leave; intros w v ws Hne.
  induction ws as [|h r IH]; simpl; [reflexivity|].
  rewrite filter_app, length_app, IH.
  assert (Hl : length (filter (has v) (leave_host w h)) = if has v h then 1 else 0).
  { unfold leave_host. destruct (index_of w (items (tb h))) as [i|] eqn:E.
    - destruct (index_of_some _ _ _ E) as [Hi Hw].
      destruct (length (items (remove (tb h) i)) =? 0) eqn:E0.
      + (* The host window goes with its last tab: v was not in it. *)
        apply Nat.eqb_eq, length_zero_iff_nil in E0. unfold remove in E0; simpl in E0.
        simpl. destruct (has v h) eqn:Hv; [|reflexivity]. exfalso.
        apply has_in in Hv. pose proof (remove_at_perm _ _ Hi) as P.
        apply (Permutation_in _ P) in Hv. rewrite E0 in Hv.
        destruct Hv as [Hv|[]]. subst. contradiction.
      + assert (Hsame : has v (Host (hid h) (key h) (htag h) (remove (tb h) i)) = has v h).
        { eapply leave_host_other; [exact Hne|]. unfold leave_host. rewrite E, E0. now left. }
        simpl. rewrite Hsame. destruct (has v h); reflexivity.
    - simpl. destruct (has v h); reflexivity. }
  rewrite Hl. destruct (has v h); reflexivity.
Qed.

Lemma in_insert_at : forall (l : list nat) i x v, In v (insert_at l i x) <-> v = x \/ In v l.
Proof.
  intros. pose proof (insert_at_perm l i x) as P. split; intro H.
  - apply (Permutation_in _ P) in H. destruct H; auto.
  - apply Permutation_sym in P. apply (Permutation_in _ P). destruct H; [left|right]; auto.
Qed.

Lemma has_add_to : forall w i h, has w (add_to w i h) = true.
Proof.
  intros; unfold add_to, insert; apply has_in; simpl. apply in_insert_at. now left.
Qed.

Lemma has_add_to_other : forall w v i h, v <> w -> has v (add_to w i h) = has v h.
Proof.
  intros; unfold add_to, insert. apply eq_true_iff_eq. rewrite !has_in; simpl.
  rewrite in_insert_at. intuition.
Qed.

(* The host windows of leave come from the host windows of before, with the
   same identity and tags. *)
Lemma leave_from : forall w ws h',
  In h' (leave w ws) -> exists h, In h ws /\ hid h' = hid h /\ htag h' = htag h.
Proof.
  unfold leave; intros w ws h' Hin. apply in_flat_map in Hin as [h [Hh Hh']].
  exists h. split; [auto|]. eapply leave_host_same; eauto.
Qed.

Lemma nodup_map_same : forall (f : host -> nat) l a b,
  NoDup (map f l) -> In a l -> In b l -> f a = f b -> a = b.
Proof.
  induction l as [|x r IH]; simpl; intros a b Hnd Ha Hb E; [contradiction|].
  inversion Hnd as [|? ? Hx Hr]; subst.
  destruct Ha as [<-|Ha], Hb as [<-|Hb].
  - reflexivity.
  - exfalso. apply Hx. rewrite E. now apply in_map.
  - exfalso. apply Hx. rewrite <- E. now apply in_map.
  - apply IH; auto.
Qed.

Lemma hosts_of_zero : forall w ws, hosts_of w ws = 0 <-> forall h, In h ws -> has w h = false.
Proof.
  unfold hosts_of; intros. rewrite length_zero_iff_nil. split.
  - intros H h Hh. apply not_true_is_false. intro Ht.
    assert (Hf : In h (filter (has w) ws)) by (apply filter_In; auto). rewrite H in Hf. destruct Hf.
  - apply filter_has_nil.
Qed.

(* The host window with the identity id stays through leave when the
   window w is not in it, and it is the only one with that identity. *)
Lemma leave_keeps_host : forall w ws h0,
  nodup_tabs ws -> NoDup (map hid ws) -> In h0 ws -> has w h0 = false ->
  filter (fun h => hid h =? hid h0) (leave w ws) = [h0].
Proof.
  unfold leave; intros w ws h0 Hnd Hid Hin Hw.
  induction ws as [|h r IH]; simpl in *; [contradiction|].
  inversion Hnd as [|? ? Hh Hr]; subst. inversion Hid as [|? ? Hhid Hidr]; subst.
  rewrite filter_app.
  destruct Hin as [<-|Hin].
  - (* h0 is the head: it stays whole, and no other host has its identity. *)
    unfold leave_host at 1. rewrite (proj2 (index_of_none _ _)) by (intro; apply has_in in H; congruence).
    simpl. rewrite Nat.eqb_refl. simpl. f_equal.
    apply filter_has_nil. intros h' Hh'. apply leave_from in Hh' as [h2 [Hh2 [E1 _]]].
    apply Nat.eqb_neq. rewrite E1. intro E. apply Hhid. rewrite <- E. now apply in_map.
  - rewrite IH by auto. simpl.
    rewrite filter_has_nil; [reflexivity|]. intros h' Hh'.
    apply leave_host_same in Hh' as [Hh' _]. apply Nat.eqb_neq. rewrite Hh'. intro E.
    apply Hhid. rewrite E. now apply in_map.
Qed.

Lemma filter_map_comp : forall (f : host -> bool) (g : host -> host) l,
  filter f (map g l) = map g (filter (fun h => f (g h)) l).
Proof.
  induction l as [|x r IH]; simpl; [reflexivity|]. destruct (f (g x)); simpl; now rewrite IH.
Qed.

(* After a window becomes a tab of the host window id, it is in exactly
   that one host window, and the other windows keep theirs. *)
Theorem add_one_host : forall ws id w i,
  nodup_tabs ws -> NoDup (map hid ws) -> hosts_of w ws <= 1 -> In id (map hid ws) ->
  hosts_of w (add ws id w i) = 1 /\
  forall v, v <> w -> hosts_of v (add ws id w i) = hosts_of v ws.
Proof.
  intros ws id w i Hnd Hid Hle Hin. unfold add.
  destruct (existsb (fun h => (hid h =? id) && has w h) ws) eqn:E.
  - (* The window is in the host window already. *)
    split; [|auto]. apply existsb_exists in E as [h [Hh E]]. apply andb_true_iff in E as [_ Hw].
    unfold hosts_of in *. assert (In h (filter (has w) ws)) by (apply filter_In; auto).
    destruct (filter (has w) ws); simpl in *; [contradiction|lia].
  - apply in_map_iff in Hin as [h0 [<- Hh0]].
    assert (Hw0 : has w h0 = false).
    { apply not_true_is_false. intro Ht.
      assert (Hex : existsb (fun h => (hid h =? hid h0) && has w h) ws = true).
      { apply existsb_exists. exists h0. split; [auto|]. now rewrite Nat.eqb_refl, Ht. }
      congruence. }
    pose proof (leave_keeps_host w ws h0 Hnd Hid Hh0 Hw0) as Hkeep.
    pose proof (proj1 (hosts_of_zero w (leave w ws)) (leave_all w ws Hnd)) as Hnone.
    split.
    + unfold hosts_of. rewrite filter_map_comp, length_map.
      replace (filter (fun h => has w (if hid h =? hid h0 then add_to w i h else h)) (leave w ws))
        with (filter (fun h => hid h =? hid h0) (leave w ws)).
      * now rewrite Hkeep.
      * apply filter_ext_in. intros h Hh. destruct (hid h =? hid h0).
        -- symmetry. apply has_add_to.
        -- symmetry. now apply Hnone.
    + intros v Hv. rewrite <- (leave_others w v ws Hv). unfold hosts_of.
      rewrite filter_map_comp, length_map. f_equal.
      apply filter_ext. intros h. destruct (hid h =? hid h0); [now apply has_add_to_other|reflexivity].
Qed.

(* With the policy that joins only a host window with the tags of the new
   window, the new window is in exactly one host window, and that host
   window has its tags. *)
Theorem join_keeps_tags : forall p ws next w k tag current,
  join_same_tags p = true -> nodup_tabs ws -> NoDup (map hid ws) ->
  hosts_of w ws = 0 -> ~ In next (map hid ws) ->
  hosts_of w (join p ws next w k tag current) = 1 /\
  Forall (fun h => has w h = true -> htag h = tag) (join p ws next w k tag current).
Proof.
  intros p ws next w k tag current Hp Hnd Hid H0 Hnext. unfold join.
  destruct (find_for p ws k tag current) as [h|] eqn:F.
  - unfold find_for in F. apply find_some in F as [Hh Hj].
    unfold joinable in Hj. rewrite Hp in Hj. simpl in Hj.
    apply andb_true_iff in Hj as [Hj _]. apply andb_true_iff in Hj as [_ Htag]. apply Nat.eqb_eq in Htag.
    split.
    + apply add_one_host; try assumption; [lia | now apply in_map].
    + apply Forall_forall. intros h' Hh' Hw. unfold add in Hh'.
      destruct (existsb (fun x => (hid x =? hid h) && has w x) ws) eqn:E.
      * exfalso. apply existsb_exists in E as [x [Hx E]]. apply andb_true_iff in E as [_ E].
        rewrite (proj1 (hosts_of_zero _ _) H0 x Hx) in E. discriminate.
      * apply in_map_iff in Hh' as [h1 [Hh1 Hin1]].
        pose proof (proj1 (hosts_of_zero w (leave w ws)) (leave_all w ws Hnd)) as Hnone.
        destruct (hid h1 =? hid h) eqn:Eid; subst h'.
        -- apply Nat.eqb_eq in Eid. unfold add_to; simpl.
           apply leave_from in Hin1 as [h2 [Hh2 [E1 E2]]]. rewrite E2.
           rewrite (nodup_map_same hid ws h2 h Hid Hh2 Hh); [auto|congruence].
        -- rewrite (Hnone h1 Hin1) in Hw. discriminate.
  - split.
    + unfold hosts_of. rewrite filter_app, length_app. unfold hosts_of in H0. rewrite H0. simpl.
      unfold has; simpl. now rewrite Nat.eqb_refl.
    + apply Forall_app. split.
      * apply Forall_forall. intros h Hh Hw. rewrite (proj1 (hosts_of_zero _ _) H0 h Hh) in Hw. discriminate.
      * constructor; [intros _; reflexivity | constructor].
Qed.


(* The merge of a host window (HW22). *)

(* The target has the tabs of both, one more for each tab of the moved host
   window. *)
Theorem merge_into_tabs : forall ts a i h,
  Permutation (items (tb (merge_into ts a i h))) (ts ++ items (tb h)) /\
  length (items (tb (merge_into ts a i h))) = length ts + length (items (tb h)).
Proof.
  intros ts a i [id k tag [l act]]; unfold merge_into; simpl.
  set (j := Nat.min i (length l)).
  split.
  - rewrite <- (firstn_skipn j l) at 3.
    rewrite !app_assoc. apply Permutation_app_tail. apply Permutation_app_comm.
  - rewrite !length_app, length_firstn, length_skipn. unfold j. lia.
Qed.

(* The tabs of the moved host window are next to each other at the gap, in
   their order, and the tabs of the target keep their order around them. *)
Theorem merge_into_order : forall ts a i h,
  let j := Nat.min i (length (items (tb h))) in
  firstn (length ts) (skipn j (items (tb (merge_into ts a i h)))) = ts /\
  firstn j (items (tb (merge_into ts a i h))) = firstn j (items (tb h)) /\
  skipn (j + length ts) (items (tb (merge_into ts a i h))) = skipn j (items (tb h)).
Proof.
  intros ts a i [id k tag [l act]]; simpl. unfold merge_into; simpl.
  set (j := Nat.min i (length l)).
  assert (Hj : length (firstn j l) = j) by (rewrite length_firstn; unfold j; lia).
  repeat split.
  - rewrite skipn_app, Hj, Nat.sub_diag, skipn_all2 by lia. simpl.
    rewrite firstn_app, Nat.sub_diag, firstn_all. simpl. apply app_nil_r.
  - rewrite firstn_app, Hj, Nat.sub_diag. simpl. rewrite app_nil_r. apply firstn_all2. lia.
  - rewrite skipn_app, Hj. replace (j + length ts - j) with (length ts) by lia.
    rewrite skipn_all2 by lia. simpl. rewrite skipn_app, Nat.sub_diag, skipn_all. reflexivity.
Qed.

(* The active tab of the moved host window is the active tab of the target,
   in range. *)
Theorem merge_into_active : forall ts a i h,
  a < length ts ->
  nth (active (tb (merge_into ts a i h))) (items (tb (merge_into ts a i h))) 0 = nth a ts 0 /\
  active (tb (merge_into ts a i h)) < length (items (tb (merge_into ts a i h))).
Proof.
  intros ts a i [id k tag [l act]] Ha; unfold merge_into, merged_active; simpl.
  set (j := Nat.min i (length l)).
  assert (Hj : length (firstn j l) = j) by (rewrite length_firstn; unfold j; lia).
  split.
  - rewrite app_nth2 by lia. rewrite Hj. replace (j + a - j) with a by lia.
    rewrite app_nth1 by lia. reflexivity.
  - rewrite !length_app, Hj. lia.
Qed.

(* The moved host window goes. *)
Theorem merge_src_goes : forall ws src dst i,
  src <> dst -> ~ In src (map hid (merge ws src dst i)).
Proof.
  intros ws src dst i Hne. unfold merge.
  destruct (src =? dst) eqn:E; [apply Nat.eqb_eq in E; lia|].
  destruct (find (fun h => hid h =? src) ws) as [h0|] eqn:F.
  - intro H. rewrite map_map in H. apply in_map_iff in H as [h [Hh Hin]].
    apply filter_In in Hin as [_ Hs]. apply negb_true_iff, Nat.eqb_neq in Hs.
    destruct (hid h =? dst) eqn:D; simpl in Hh; [|congruence].
    unfold merge_into in Hh; simpl in Hh. apply Nat.eqb_eq in D. lia.
  - intro H. apply in_map_iff in H as [h [Hh Hin]].
    eapply find_none in F; eauto. apply Nat.eqb_neq in F. congruence.
Qed.

(* The other host windows stay as they are, and a drop on its own tab bar
   changes nothing. *)
Theorem merge_others : forall ws src dst i h,
  In h ws -> hid h <> src -> hid h <> dst -> In h (merge ws src dst i).
Proof.
  intros ws src dst i h Hin Hs Hd. unfold merge.
  destruct (src =? dst); [assumption|].
  destruct (find (fun h => hid h =? src) ws); [|assumption].
  apply in_map_iff. exists h. split.
  - destruct (hid h =? dst) eqn:D; [apply Nat.eqb_eq in D; congruence|reflexivity].
  - apply filter_In. split; [assumption|]. apply negb_true_iff, Nat.eqb_neq. assumption.
Qed.

Theorem merge_same : forall ws h i, merge ws h h i = ws.
Proof. intros; unfold merge; rewrite Nat.eqb_refl; reflexivity. Qed.

Lemma has_merge_into : forall ts a i h w,
  has w (merge_into ts a i h) = existsb (Nat.eqb w) ts || has w h.
Proof.
  intros ts a i [id k tag [l act]] w; unfold has, merge_into; simpl.
  set (j := Nat.min i (length l)).
  rewrite !existsb_app. rewrite <- (firstn_skipn j l) at 3. rewrite existsb_app.
  destruct (existsb (Nat.eqb w) ts), (existsb (Nat.eqb w) (firstn j l)), (existsb (Nat.eqb w) (skipn j l)); reflexivity.
Qed.

(* After the merge, a window of the moved host window is in a host window
   exactly when that host window is the target. *)
Theorem merge_moves_windows : forall ws src dst i w h',
  src <> dst -> In src (map hid ws) ->
  (forall h, In h ws -> (has w h = true <-> hid h = src)) ->
  In h' (merge ws src dst i) -> (has w h' = true <-> hid h' = dst).
Proof.
  intros ws src dst i w h' Hne Hsrc Hw Hin. unfold merge in Hin.
  destruct (src =? dst) eqn:E; [apply Nat.eqb_eq in E; lia|].
  destruct (find (fun h => hid h =? src) ws) as [h0|] eqn:F.
  2:{ exfalso. apply in_map_iff in Hsrc as [h [Hh Hhin]].
      pose proof (find_none _ _ F h Hhin) as Fh. simpl in Fh. apply Nat.eqb_neq in Fh. congruence. }
  apply find_some in F as [Hh0 Hid0]. apply Nat.eqb_eq in Hid0.
  assert (Hw0 : has w h0 = true) by (apply Hw; assumption).
  apply in_map_iff in Hin as [h [<- Hhin]]. apply filter_In in Hhin as [Hhin Hhs].
  apply negb_true_iff, Nat.eqb_neq in Hhs.
  destruct (hid h =? dst) eqn:D.
  - apply Nat.eqb_eq in D. rewrite has_merge_into. unfold has in Hw0. rewrite Hw0. simpl.
    unfold merge_into; simpl. tauto.
  - apply Nat.eqb_neq in D. split; intro H.
    + apply Hw in H; [congruence|assumption].
    + congruence.
Qed.

(* The floating state of a host window (HW21). *)

(* A move of the host window: it keeps its tabs, in their order, in that
   host window, and all of them take the new state: they float with the
   drag, and are tiled with the drop at an edge. *)
Theorem bar_move_keeps_tabs : forall f w next h,
  move_state on_bar f w next h = [set_all f h] /\
  map wid (wins (set_all f h)) = map wid (wins h) /\
  fid (set_all f h) = fid h /\
  forallb (fun x => Bool.eqb (floating x) f) (wins (set_all f h)) = true.
Proof.
  intros f w next [id ws]; unfold set_all; simpl. repeat split.
  - rewrite map_map. apply map_ext. reflexivity.
  - apply forallb_forall. intros x Hx. apply in_map_iff in Hx as [y [<- _]]. simpl. apply eqb_reflx.
Qed.

(* A move of one tab: the tab floats alone in a host window of its own, and
   the other tabs keep their host window with their states. *)
Theorem tab_drag_takes_out : forall w next h,
  In (FHost next [FWindow w true]) (drag_float on_tab w next h) /\
  (forall h', In h' (drag_float on_tab w next h) -> fid h' = next \/
     (fid h' = fid h /\ wins h' = filter (fun x => negb (wid x =? w)) (wins h))) /\
  (filter (fun x => negb (wid x =? w)) (wins h) <> [] ->
     In (FHost (fid h) (filter (fun x => negb (wid x =? w)) (wins h))) (drag_float on_tab w next h)) /\
  (filter (fun x => negb (wid x =? w)) (wins h) = [] ->
     drag_float on_tab w next h = [FHost next [FWindow w true]]).
Proof.
  intros w next [id ws]; unfold drag_float, move_state, set_one; simpl.
  set (rest := filter (fun x => negb (wid x =? w)) ws).
  repeat split.
  - apply in_or_app. right. left. reflexivity.
  - intros h' Hin. apply in_app_or in Hin as [Hin | [<- | []]].
    + destruct (length rest =? 0); simpl in Hin; [contradiction|].
      destruct Hin as [<- | []]. right. split; reflexivity.
    + left. reflexivity.
  - intro Hne. destruct (length rest =? 0) eqn:E.
    + apply Nat.eqb_eq, length_zero_iff_nil in E. contradiction.
    + left. reflexivity.
  - intro Hnil. rewrite Hnil. reflexivity.
Qed.

(* The tabs that stay keep their states: a host window that was tiled or
   floating with all its tabs stays so. *)
Lemma uniform_filter : forall (p : fwindow -> bool) id ws,
  uniform (FHost id ws) = true -> uniform (FHost id (filter p ws)) = true.
Proof.
  intros p id ws H. unfold uniform in *; simpl in *.
  destruct ws as [|w0 r]; [reflexivity|].
  simpl in H. apply andb_true_iff in H as [_ H]. rewrite forallb_forall in H.
  destruct (filter p (w0 :: r)) as [|x xs] eqn:F; [reflexivity|].
  apply forallb_forall. intros y Hy.
  assert (Hxf : In x (filter p (w0 :: r))) by (rewrite F; left; reflexivity).
  apply filter_In in Hxf as [Hx _].
  assert (Hyf : In y (filter p (w0 :: r))) by (rewrite F; assumption).
  apply filter_In in Hyf as [Hy' _].
  assert (Hfx : floating x = floating w0).
  { destruct Hx as [<- | Hx]; [reflexivity|]. apply H in Hx. apply eqb_prop in Hx. assumption. }
  assert (Hfy : floating y = floating w0).
  { destruct Hy' as [<- | Hy']; [reflexivity|]. apply H in Hy'. apply eqb_prop in Hy'. assumption. }
  rewrite Hfx, Hfy. apply eqb_reflx.
Qed.

Theorem move_uniform : forall g f w next h h',
  uniform h = true -> In h' (move_state g f w next h) -> uniform h' = true.
Proof.
  intros g f w next [id ws] h' Hu Hin. destruct g; unfold move_state, set_one in Hin; simpl in Hin.
  - apply in_app_or in Hin as [Hin | [<- | []]]; [|unfold uniform; simpl; rewrite eqb_reflx; reflexivity].
    destruct (length (filter (fun x => negb (wid x =? w)) ws) =? 0) eqn:E; simpl in Hin; [contradiction|].
    destruct Hin as [<- | []]. apply uniform_filter. assumption.
  - destruct Hin as [<- | []]. unfold uniform, set_all; simpl.
    destruct ws as [|w0 r]; [reflexivity|]. simpl. rewrite eqb_reflx. simpl.
    apply forallb_forall. intros x Hx. apply in_map_iff in Hx as [y [<- _]]. simpl. apply eqb_reflx.
Qed.

(* HW23: a change of the tags of a tab moves its host window with all its
   tabs. The tabs and the active tab of every host window stay, the host
   windows keep their identities (none goes, none joins), every window stays
   in the host windows it was in, the host window of the window takes the
   new tags and the other host windows keep theirs. *)
Theorem retag_keeps_tabs : forall p ws next w k tag current,
  retag_moves_host p = true ->
  map tb (retag p ws next w k tag current) = map tb ws.
Proof.
  intros p ws next w k tag current Hp. unfold retag. rewrite Hp, map_map.
  apply map_ext. intros h. unfold retag_host. destruct (has w h); reflexivity.
Qed.

Theorem retag_keeps_hosts : forall p ws next w k tag current,
  retag_moves_host p = true ->
  map hid (retag p ws next w k tag current) = map hid ws.
Proof.
  intros p ws next w k tag current Hp. unfold retag. rewrite Hp, map_map.
  apply map_ext. intros h. unfold retag_host. destruct (has w h); reflexivity.
Qed.

Theorem retag_tags : forall p ws next w k tag current,
  retag_moves_host p = true ->
  map htag (retag p ws next w k tag current)
    = map (fun h => if has w h then tag else htag h) ws.
Proof.
  intros p ws next w k tag current Hp. unfold retag. rewrite Hp, map_map.
  apply map_ext. intros h. unfold retag_host. destruct (has w h); reflexivity.
Qed.

Theorem retag_keeps_membership : forall p ws next w k tag current v,
  retag_moves_host p = true ->
  hosts_of v (retag p ws next w k tag current) = hosts_of v ws.
Proof.
  intros p ws next w k tag current v Hp. unfold retag. rewrite Hp. unfold hosts_of.
  induction ws as [|h ws IH]; simpl; [reflexivity|].
  assert (E : has v (retag_host w tag h) = has v h)
    by (unfold retag_host; destruct (has w h); reflexivity).
  rewrite E. destruct (has v h); simpl; [f_equal|]; apply IH.
Qed.

(* The maximized state of a host window (HW20), for a decision mv that
   gives the window that shows the state of the window that hides, and
   the window that hides no state (tabs.maximize_moves; Findings.v applies
   these to the code). *)
Lemma length_set_nth : forall l i b, length (set_nth l i b) = length l.
Proof. induction l as [|x l IH]; intros [|i] b; simpl; auto. Qed.

Lemma nth_set_nth_eq : forall l i b, i < length l -> nth i (set_nth l i b) false = b.
Proof.
  induction l as [|x l IH]; intros [|i] b H; simpl in *; try lia; try (apply IH; lia); auto.
Qed.

Lemma nth_set_nth_neq : forall l i k b, i <> k -> nth k (set_nth l i b) false = nth k l false.
Proof.
  induction l as [|x l IH]; intros [|i] [|k] b H; simpl; auto; try lia.
Qed.

Lemma length_drop_at : forall (l : list bool) p, p < length l -> length (drop_at l p) = length l - 1.
Proof.
  intros l p H. unfold drop_at. rewrite length_app, length_firstn, length_skipn. lia.
Qed.

Lemma nth_drop_at : forall (l : list bool) p i, p < length l ->
  nth i (drop_at l p) false = if i <? p then nth i l false else nth (S i) l false.
Proof.
  intros l p i H. unfold drop_at.
  destruct (Nat.ltb_spec i p).
  - rewrite app_nth1 by (rewrite length_firstn; lia).
    revert l p H H0. induction i as [|i IH]; intros [|x l] [|p] H H0; simpl in *; try lia; auto.
    apply IH; lia.
  - rewrite app_nth2 by (rewrite length_firstn; lia).
    rewrite length_firstn, Nat.min_l by lia.
    rewrite nth_skipn. f_equal. lia.
Qed.

Section Maximized.
Variable mv : bool -> bool * bool.
Hypothesis mv_moves : forall p, mv p = (p, false).

(* HW20: the focus of another tab or pane keeps the host window maximized,
   or not maximized. *)
Theorem take_keeps_maximized : forall h j,
  j < length (maxed h) -> host_maximized (take mv h j) = host_maximized h.
Proof.
  intros h j Hj. unfold take. destruct (j =? mactive h); [reflexivity|].
  unfold host_maximized at 1; simpl.
  rewrite nth_set_nth_eq by (rewrite length_set_nth; exact Hj).
  rewrite mv_moves. reflexivity.
Qed.

(* HW20: after the focus of another tab or pane, only the active tab can be
   maximized: the tab that hides is not. *)
Theorem take_only_active : forall h j,
  only_active h -> mactive h < length (maxed h) -> j < length (maxed h) ->
  only_active (take mv h j).
Proof.
  intros h j Ho Ha Hj. unfold take. destruct (Nat.eqb_spec j (mactive h)); [exact Ho|].
  intros i Hi; simpl in Hi |- *.
  rewrite nth_set_nth_neq by lia.
  destruct (Nat.eq_dec i (mactive h)) as [->|Hne].
  - rewrite nth_set_nth_eq by exact Ha. rewrite mv_moves. reflexivity.
  - rewrite nth_set_nth_neq by lia. apply Ho. exact Hne.
Qed.

(* HW20: when the active tab leaves, the host window keeps its state with
   the next tab, and the tab that leaves is not maximized. *)
Theorem leave_keeps_maximized : forall h h' b,
  mactive h < length (maxed h) -> leave_active mv h = Some (h', b) ->
  host_maximized h' = host_maximized h /\ b = false.
Proof.
  intros h h' b Ha E. unfold leave_active in E.
  destruct (active_after_removal (mactive h) (mactive h) (length (maxed h))) as [a|] eqn:Ea; [|discriminate].
  inversion E; subst; clear E. split; [|reflexivity].
  pose proof (removal_in_range _ _ _ _ Ha Ha Ea) as Hr.
  unfold host_maximized at 1; simpl.
  rewrite nth_set_nth_eq by (rewrite length_drop_at by exact Ha; exact Hr).
  rewrite mv_moves. reflexivity.
Qed.

(* HW20: when the active tab leaves, only the new active tab can be
   maximized. *)
Theorem leave_only_active : forall h h' b,
  only_active h -> mactive h < length (maxed h) -> leave_active mv h = Some (h', b) ->
  only_active h'.
Proof.
  intros h h' b Ho Ha E. unfold leave_active in E.
  destruct (active_after_removal (mactive h) (mactive h) (length (maxed h))) as [a|] eqn:Ea; [|discriminate].
  inversion E; subst; clear E. intros i Hi; simpl in Hi |- *.
  rewrite nth_set_nth_neq by lia.
  rewrite nth_drop_at by exact Ha.
  destruct (Nat.ltb_spec i (mactive h)); apply Ho; lia.
Qed.

End Maximized.
