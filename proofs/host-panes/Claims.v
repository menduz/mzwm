(* What holds for the panes of a host window. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From HostPanes Require Import Model.

(* The lemmas of the lists. *)

Lemma nodup_app_disjoint : forall (l r : list nat) p, NoDup (l ++ r) -> In p l -> ~ In p r.
Proof.
  induction l as [|x l IH]; simpl; intros r p H Hin; [contradiction|].
  inversion H as [|? ? Hn Hnd]; subst. destruct Hin as [-> | Hin].
  - intro Hr. apply Hn. apply in_or_app. auto.
  - eapply IH; eauto.
Qed.

Lemma nodup_app_disjoint_r : forall (l r : list nat) p, NoDup (l ++ r) -> In p r -> ~ In p l.
Proof. intros l r p H Hr Hl. eapply nodup_app_disjoint; eauto. Qed.

Lemma flat_map_id : forall (f : nat -> list nat) l, (forall x, In x l -> f x = [x]) -> flat_map f l = l.
Proof.
  induction l as [|x l IH]; simpl; intros H; [reflexivity|].
  rewrite H by (left; reflexivity). simpl. f_equal. apply IH. intros y Hy. apply H. right. assumption.
Qed.

Lemma filter_all : forall (l : list nat), filter (fun _ => true) l = l.
Proof. induction l; simpl; [reflexivity | f_equal; assumption]. Qed.

Lemma pane_count_pos : forall t, 1 <= length (panes t).
Proof.
  induction t as [| id lay n dn l IHl r IHr]; simpl; [lia|]. rewrite length_app. lia.
Qed.

(* The split of a pane (HW18). *)

Lemma panes_split_other : forall t p d num den sid nid ts a,
  ~ In p (panes t) -> split t p d num den sid nid ts a = t.
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p d num den sid nid ts a H; simpl in *.
  - destruct (id =? p) eqn:E; [apply Nat.eqb_eq in E; subst; exfalso; apply H; left; reflexivity | reflexivity].
  - rewrite IHl, IHr; [reflexivity | | ]; intro Hin; apply H; apply in_or_app; auto.
Qed.

(* A split adds one pane: the new one, next to the pane that splits. *)
Theorem split_adds_pane : forall t p d num den sid nid ts a,
  NoDup (panes t) -> In p (panes t) ->
  pane_count (split t p d num den sid nid ts a) = S (pane_count t) /\
  panes (split t p d num den sid nid ts a) =
    flat_map (fun q => if q =? p then (if first_of d then [nid; p] else [p; nid]) else [q]) (panes t).
Proof.
  unfold pane_count.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p d num den sid nid ts a Hnd Hin; simpl in *.
  - destruct Hin as [<- | []]. rewrite Nat.eqb_refl. destruct (first_of d); simpl; auto.
  - apply NoDup_app_remove_r in Hnd as Hl. apply NoDup_app_remove_l in Hnd as Hr.
    apply in_app_or in Hin as [Hin | Hin].
    + specialize (IHl p d num den sid nid ts a Hl Hin) as [IH1 IH2].
      assert (Hnr : ~ In p (panes r)) by (eapply nodup_app_disjoint; eauto).
      rewrite (panes_split_other r) by assumption.
      rewrite flat_map_app, length_app, length_app, IH1, IH2.
      split; [lia|]. f_equal.
      rewrite flat_map_id; [reflexivity|]. intros q Hq. destruct (q =? p) eqn:E; [|reflexivity].
      apply Nat.eqb_eq in E; subst; contradiction.
    + specialize (IHr p d num den sid nid ts a Hr Hin) as [IH1 IH2].
      assert (Hnl : ~ In p (panes l)) by (eapply nodup_app_disjoint_r; eauto).
      rewrite (panes_split_other l) by assumption.
      rewrite flat_map_app, length_app, length_app, IH1, IH2.
      split; [lia|]. f_equal.
      rewrite flat_map_id; [reflexivity|]. intros q Hq. destruct (q =? p) eqn:E; [|reflexivity].
      apply Nat.eqb_eq in E; subst; contradiction.
Qed.

(* The tabs of the tree after a split: the tabs of the new pane go next to
   the tabs of the pane, before them at the left or above, after them at
   the right or below; the other tabs stay in their order. *)
Fixpoint tabs_with (t : tree) (p : nat) (ts : list nat) (before : bool) : list nat :=
  match t with
  | Pane id tabs _ => if id =? p then (if before then ts ++ tabs else tabs ++ ts) else tabs
  | Split _ _ _ _ l r => tabs_with l p ts before ++ tabs_with r p ts before
  end.

Theorem split_tabs : forall t p d num den sid nid ts a,
  tabs_of (split t p d num den sid nid ts a) = tabs_with t p ts (first_of d).
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros; simpl.
  - destruct (id =? p); [destruct (first_of d); reflexivity | reflexivity].
  - rewrite IHl, IHr. reflexivity.
Qed.

(* The new pane has the tabs of the drop, with its active tab, and the pane
   keeps its tabs. *)
Lemma find_pane_none : forall t p, ~ In p (panes t) -> find_pane t p = None.
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p H; simpl in *.
  - destruct (id =? p) eqn:E; [apply Nat.eqb_eq in E; subst; exfalso; auto | reflexivity].
  - rewrite IHl, IHr; auto; intro Hin; apply H; apply in_or_app; auto.
Qed.

Theorem split_new_pane : forall t p d num den sid nid ts a,
  In p (panes t) -> ~ In nid (panes t) ->
  find_pane (split t p d num den sid nid ts a) nid = Some (ts, a).
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p d num den sid nid ts a Hin Hnid; simpl in *.
  - destruct Hin as [<- | []]. rewrite Nat.eqb_refl. destruct (first_of d); simpl.
    + rewrite Nat.eqb_refl. reflexivity.
    + destruct (id =? nid) eqn:E; [apply Nat.eqb_eq in E; subst; exfalso; auto|]. rewrite Nat.eqb_refl. reflexivity.
  - assert (Hl : ~ In nid (panes l)) by (intro H; apply Hnid; apply in_or_app; auto).
    assert (Hr : ~ In nid (panes r)) by (intro H; apply Hnid; apply in_or_app; auto).
    apply in_app_or in Hin as [Hin | Hin].
    + rewrite IHl by assumption. reflexivity.
    + destruct (in_dec Nat.eq_dec p (panes l)) as [Hpl | Hpl].
      * rewrite IHl by assumption. reflexivity.
      * rewrite panes_split_other with (t := l) by assumption.
        rewrite find_pane_none by assumption.
        apply IHr; assumption.
Qed.

Theorem split_keeps_pane : forall t p d num den sid nid ts a,
  nid <> p -> find_pane (split t p d num den sid nid ts a) p = find_pane t p.
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p d num den sid nid ts a Hne; simpl.
  - destruct (id =? p) eqn:E; [|simpl; rewrite E; reflexivity]. apply Nat.eqb_eq in E; subst.
    destruct (first_of d); simpl.
    + destruct (nid =? p) eqn:E2; [apply Nat.eqb_eq in E2; contradiction|]. rewrite Nat.eqb_refl. reflexivity.
    + rewrite Nat.eqb_refl. reflexivity.
  - rewrite IHl, IHr; auto.
Qed.

(* The shape of the split at a pane: the layout of the direction, the new
   pane first at the left or above with the share, else second with the
   rest of the share. *)
Theorem split_shape : forall p tabs act d num den sid nid ts a,
  split (Pane p tabs act) p d num den sid nid ts a =
    if first_of d then Split sid (layout_of d) num den (Pane nid ts a) (Pane p tabs act)
    else Split sid (layout_of d) (den - num) den (Pane p tabs act) (Pane nid ts a).
Proof. intros. simpl. rewrite Nat.eqb_refl. reflexivity. Qed.

(* A pane goes (HW19). *)

Lemma is_pane_true : forall t p, is_pane t p = true -> exists tabs a, t = Pane p tabs a.
Proof.
  intros [id tabs a | ] p H; simpl in H; [|discriminate].
  apply Nat.eqb_eq in H; subst. eauto.
Qed.

Lemma remove_other : forall t p, ~ In p (panes t) -> remove t p = t.
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p H; simpl in *; [reflexivity|].
  assert (Hl : ~ In p (panes l)) by (intro Hin; apply H; apply in_or_app; auto).
  assert (Hr : ~ In p (panes r)) by (intro Hin; apply H; apply in_or_app; auto).
  destruct (is_pane l p) eqn:El.
  { apply is_pane_true in El as [tabs [a ->]]. simpl in Hl. exfalso; auto. }
  destruct (is_pane r p) eqn:Er.
  { apply is_pane_true in Er as [tabs [a ->]]. simpl in Hr. exfalso; auto. }
  rewrite IHl, IHr; auto.
Qed.

(* After the removal of a pane of a host window with panes, that pane is
   gone and the other panes stay, in their order. *)
Theorem remove_pane_goes : forall t p,
  NoDup (panes t) -> In p (panes t) -> pane_count t >= 2 ->
  panes (remove t p) = filter (fun q => negb (q =? p)) (panes t).
Proof.
  unfold pane_count.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p Hnd Hin Hn; simpl in *; [lia|].
  apply NoDup_app_remove_r in Hnd as Hl. apply NoDup_app_remove_l in Hnd as Hr.
  rewrite filter_app.
  destruct (is_pane l p) eqn:El.
  { apply is_pane_true in El as [tabs [a ->]]. simpl in *. rewrite Nat.eqb_refl. simpl.
    assert (Hnr : ~ In p (panes r)) by (inversion Hnd; assumption).
    rewrite filter_ext_in with (g := fun _ => true); [rewrite filter_all; reflexivity|].
    intros q Hq. destruct (q =? p) eqn:E; [apply Nat.eqb_eq in E; subst; contradiction | reflexivity]. }
  destruct (is_pane r p) eqn:Er.
  { apply is_pane_true in Er as [tabs [a ->]]. simpl in *. rewrite Nat.eqb_refl. simpl.
    assert (Hnl : ~ In p (panes l)) by (eapply nodup_app_disjoint_r; eauto; left; reflexivity).
    rewrite filter_ext_in with (g := fun _ => true); [rewrite filter_all, app_nil_r; reflexivity|].
    intros q Hq. destruct (q =? p) eqn:E; [apply Nat.eqb_eq in E; subst; contradiction | reflexivity]. }
  simpl.
  apply in_app_or in Hin as [Hin | Hin].
  - assert (Hnr : ~ In p (panes r)) by (eapply nodup_app_disjoint; eauto).
    rewrite remove_other with (t := r) by assumption.
    assert (Hcount : length (panes l) >= 2).
    { destruct l as [id' tabs' a' | id' lay' n' dn' l1 l2]; simpl in *.
      - destruct Hin as [<- | []]. rewrite Nat.eqb_refl in El. discriminate.
      - rewrite length_app. pose proof (pane_count_pos l1). pose proof (pane_count_pos l2). lia. }
    rewrite IHl by (auto; lia). simpl. f_equal.
    rewrite filter_ext_in with (g := fun _ => true); [rewrite filter_all; reflexivity|].
    intros q Hq. destruct (q =? p) eqn:E; [apply Nat.eqb_eq in E; subst; contradiction | reflexivity].
  - assert (Hnl : ~ In p (panes l)) by (eapply nodup_app_disjoint_r; eauto).
    rewrite remove_other with (t := l) by assumption.
    assert (Hcount : length (panes r) >= 2).
    { destruct r as [id' tabs' a' | id' lay' n' dn' r1 r2]; simpl in *.
      - destruct Hin as [<- | []]. rewrite Nat.eqb_refl in Er. discriminate.
      - rewrite length_app. pose proof (pane_count_pos r1). pose proof (pane_count_pos r2). lia. }
    rewrite IHr by (auto; lia). simpl. f_equal.
    rewrite filter_ext_in with (g := fun _ => true); [rewrite filter_all; reflexivity|].
    intros q Hq. destruct (q =? p) eqn:E; [apply Nat.eqb_eq in E; subst; contradiction | reflexivity].
Qed.

(* The sibling of the pane takes the place of their split: it is a node of
   the tree after the removal, with all its panes. *)
Fixpoint subtrees (t : tree) : list tree :=
  t :: match t with
       | Pane _ _ _ => []
       | Split _ _ _ _ l r => subtrees l ++ subtrees r
       end.

Lemma subtrees_self : forall t, In t (subtrees t).
Proof. intros [|]; simpl; left; reflexivity. Qed.

Theorem remove_sibling_stays : forall t p s,
  NoDup (panes t) -> sibling t p = Some s ->
  In s (subtrees (remove t p)) /\ incl (panes s) (panes (remove t p)).
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p s Hnd Hs; simpl in *; [discriminate|].
  apply NoDup_app_remove_r in Hnd as Hl. apply NoDup_app_remove_l in Hnd as Hr.
  destruct (is_pane l p) eqn:El.
  { injection Hs as <-. split; [apply subtrees_self | apply incl_refl]. }
  destruct (is_pane r p) eqn:Er.
  { injection Hs as <-. split; [apply subtrees_self | apply incl_refl]. }
  destruct (sibling l p) as [s'|] eqn:Sl.
  - injection Hs as ->. specialize (IHl p s Hl Sl) as [IH1 IH2].
    split.
    + right. apply in_or_app. left. assumption.
    + intros q Hq. apply in_or_app. left. apply IH2. assumption.
  - specialize (IHr p s Hr Hs) as [IH1 IH2].
    split.
    + right. apply in_or_app. right. assumption.
    + intros q Hq. apply in_or_app. right. apply IH2. assumption.
Qed.

(* The focus after a pane goes: a pane of the tree, the first pane of the
   sibling when the pane had the focus. *)
Lemma first_pane_in : forall t, In (first_pane t) (panes t).
Proof.
  induction t as [| id lay n dn l IHl r IHr]; simpl; [left; reflexivity|].
  apply in_or_app. left. assumption.
Qed.

Lemma sibling_some : forall t p, In p (panes t) -> pane_count t >= 2 -> NoDup (panes t) ->
  exists s, sibling t p = Some s.
Proof.
  unfold pane_count.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros p Hin Hn Hnd; simpl in *; [lia|].
  apply NoDup_app_remove_r in Hnd as Hl. apply NoDup_app_remove_l in Hnd as Hr.
  destruct (is_pane l p) eqn:El; [eauto|]. destruct (is_pane r p) eqn:Er; [eauto|].
  apply in_app_or in Hin as [Hin | Hin].
  - assert (Hc : length (panes l) >= 2).
    { destruct l as [id' tabs' a' | id' lay' n' dn' l1 l2]; simpl in *.
      - destruct Hin as [<- | []]. rewrite Nat.eqb_refl in El. discriminate.
      - rewrite length_app. pose proof (pane_count_pos l1). pose proof (pane_count_pos l2). lia. }
    destruct (IHl p Hin Hc Hl) as [s Hs]. rewrite Hs. eauto.
  - assert (Hc : length (panes r) >= 2).
    { destruct r as [id' tabs' a' | id' lay' n' dn' r1 r2]; simpl in *.
      - destruct Hin as [<- | []]. rewrite Nat.eqb_refl in Er. discriminate.
      - rewrite length_app. pose proof (pane_count_pos r1). pose proof (pane_count_pos r2). lia. }
    destruct (IHr p Hin Hc Hr) as [s Hs]. rewrite Hs. destruct (sibling l p); eauto.
Qed.

Theorem focus_after_in_tree : forall t p f,
  NoDup (panes t) -> In p (panes t) -> pane_count t >= 2 -> In f (panes t) ->
  In (focus_after t p f) (panes (remove t p)).
Proof.
  intros t p f Hnd Hp Hn Hf. unfold focus_after.
  destruct (f =? p) eqn:E.
  - apply Nat.eqb_eq in E; subst.
    destruct (sibling_some t p Hp Hn Hnd) as [s Hs]. rewrite Hs.
    destruct (remove_sibling_stays t p s Hnd Hs) as [_ Hincl].
    apply Hincl. apply first_pane_in.
  - apply Nat.eqb_neq in E.
    rewrite remove_pane_goes by assumption. apply filter_In. split; [assumption|].
    apply negb_true_iff, Nat.eqb_neq. assumption.
Qed.

(* The focus of a tab focuses its pane, and the tab is the window of the
   host window in the layout (HW17). *)
Lemma index_of_nth : forall w l, In w l -> nth_error l (index_of w l) = Some w.
Proof.
  induction l as [|x l IH]; simpl; intros Hin; [contradiction|].
  destruct (x =? w) eqn:E.
  - apply Nat.eqb_eq in E; subst. reflexivity.
  - apply Nat.eqb_neq in E. destruct Hin as [-> | Hin]; [contradiction|]. simpl. apply IH. assumption.
Qed.

Lemma pane_of_in : forall t w p, pane_of t w = Some p -> In p (panes t).
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros w p H; simpl in *.
  - destruct (existsb (Nat.eqb w) tabs); [injection H as <-; left; reflexivity | discriminate].
  - destruct (pane_of l w) eqn:Hl.
    + injection H as <-. apply in_or_app. left. eapply IHl; eauto.
    + apply in_or_app. right. eapply IHr; eauto.
Qed.

Lemma activate_in_panes : forall l w p, In p (panes (activate_in l w)) -> In p (panes l).
Proof.
  intros l w p Hin. induction l as [id' tabs' a' | id' lay' n' dn' l1 IH1 l2 IH2]; simpl in *.
  - destruct (existsb (Nat.eqb w) tabs'); simpl in *; assumption.
  - apply in_app_or in Hin as [Hin | Hin]; apply in_or_app; auto.
Qed.

Lemma find_pane_activate : forall t w p,
  NoDup (panes t) -> pane_of t w = Some p ->
  exists tabs a, find_pane t p = Some (tabs, a) /\ In w tabs /\ find_pane (activate_in t w) p = Some (tabs, index_of w tabs).
Proof.
  induction t as [id tabs act | id lay n dn l IHl r IHr]; intros w p Hnd H; simpl in *.
  - destruct (existsb (Nat.eqb w) tabs) eqn:Ex; [|discriminate]. injection H as <-.
    rewrite Nat.eqb_refl. exists tabs, act. split; [reflexivity|]. split.
    + apply existsb_exists in Ex as [x [Hx Hw]]. apply Nat.eqb_eq in Hw. subst. assumption.
    + simpl. rewrite Nat.eqb_refl. reflexivity.
  - apply NoDup_app_remove_r in Hnd as Hl. apply NoDup_app_remove_l in Hnd as Hr.
    destruct (pane_of l w) eqn:Pl.
    + injection H as ->. destruct (IHl w p Hl Pl) as [tabs [a [F1 [Hw F2]]]].
      exists tabs, a. rewrite F1, F2. auto.
    + destruct (IHr w p Hr H) as [tabs [a [F1 [Hw F2]]]].
      assert (Hpl : ~ In p (panes l)) by (eapply nodup_app_disjoint_r; eauto; eapply pane_of_in; eauto).
      assert (Hpl' : ~ In p (panes (activate_in l w))) by (intro Hin; apply Hpl; eapply activate_in_panes; eauto).
      rewrite (find_pane_none l p Hpl), (find_pane_none (activate_in l w) p Hpl').
      exists tabs, a. auto.
Qed.

Theorem activate_focus : forall t f w p,
  NoDup (panes t) -> pane_of t w = Some p ->
  snd (activate t f w) = p /\ active_window (fst (activate t f w)) (snd (activate t f w)) = Some w.
Proof.
  intros t f w p Hnd H. unfold activate. rewrite H. simpl. split; [reflexivity|].
  unfold active_window. destruct (find_pane_activate t w p Hnd H) as [tabs [a [_ [Hw F]]]].
  rewrite F. apply index_of_nth. assumption.
Qed.

(* The places of the panes (HW15). *)

(* One slot for each pane, in the order of the panes. *)
Theorem slots_panes : forall t r gap, map fst (slots t r gap) = panes t.
Proof.
  induction t as [id tabs act | id [|] n dn l IHl r IHr]; intros rr gap; simpl; try reflexivity;
    rewrite map_app, IHl, IHr; reflexivity.
Qed.

(* The first side of a split fits: with the share num / den at most 1, it
   leaves the band and the second side. *)
Theorem first_size_fits : forall size gap num den,
  0 < den -> num <= den -> first_size size gap num den <= size - gap.
Proof.
  intros size gap num den Hden Hnum. unfold first_size.
  apply Nat.lt_succ_r. apply Nat.Div0.div_lt_upper_bound. nia.
Qed.

(* A split of two panes divides its place: the first side gets round(ratio
   x (size - gap)) px, the band gap px, the second side the rest, side by
   side or one above the other. *)
Theorem split_divides : forall id a b ta tb aa ab n dn r gap,
  0 < dn -> n <= dn -> gap <= rw r -> gap <= rh r ->
  let lw := first_size (rw r) gap n dn in
  let lh := first_size (rh r) gap n dn in
  slots (Split id Horizontal n dn (Pane a ta aa) (Pane b tb ab)) r gap =
    [(a, Rect (rx r) (ry r) lw (rh r)); (b, Rect (rx r + lw + gap) (ry r) (rw r - lw - gap) (rh r))] /\
  lw + gap + (rw r - lw - gap) = rw r /\
  slots (Split id Vertical n dn (Pane a ta aa) (Pane b tb ab)) r gap =
    [(a, Rect (rx r) (ry r) (rw r) lh); (b, Rect (rx r) (ry r + lh + gap) (rw r) (rh r - lh - gap))] /\
  lh + gap + (rh r - lh - gap) = rh r.
Proof.
  intros id a b ta tb aa ab n dn r gap Hdn Hn Hw Hh lw lh.
  pose proof (first_size_fits (rw r) gap n dn Hdn Hn).
  pose proof (first_size_fits (rh r) gap n dn Hdn Hn).
  repeat split; try reflexivity; unfold lw, lh; lia.
Qed.

(* The ratio after a drag of the band (HW15): between the limits, so each
   side keeps the minimum when the split has room for both. *)
Theorem ratio_at_bounds : forall pos size gap min,
  0 < size - gap ->
  Nat.min 500 (1000 * min / (size - gap)) <= ratio_at pos size gap min /\
  ratio_at pos size gap min <= Nat.max 500 (1000 - 1000 * min / (size - gap)).
Proof.
  intros pos size gap min Ha. unfold ratio_at. cbv zeta.
  destruct (size - gap =? 0) eqn:E; [apply Nat.eqb_eq in E; lia|].
  split; [apply Nat.le_max_l|].
  apply Nat.max_lub; [|apply Nat.le_min_l].
  apply Nat.min_le_iff. left. apply Nat.le_max_l.
Qed.

Theorem ratio_at_keeps_min : forall pos size gap min,
  2 * min <= size - gap -> 0 < size - gap ->
  1000 * min / (size - gap) <= ratio_at pos size gap min /\
  ratio_at pos size gap min <= 1000 - 1000 * min / (size - gap).
Proof.
  intros pos size gap min Hroom Ha.
  assert (Hhalf : 1000 * min / (size - gap) <= 500).
  { apply Nat.Div0.div_le_upper_bound. lia. }
  destruct (ratio_at_bounds pos size gap min Ha) as [Hlo Hhi].
  split.
  - etransitivity; [|apply Hlo]. apply Nat.min_glb; lia.
  - etransitivity; [apply Hhi|]. apply Nat.max_lub; lia.
Qed.

(* A drop on a pane (HW18): the center when the point is zone percent or
   more from every edge, else the nearest edge. *)
Theorem drop_center_iff : forall x y w h zone,
  0 < w -> 0 < h ->
  let m := Nat.min (Nat.min (x * h) (y * w)) (Nat.min ((w - x) * h) ((h - y) * w)) in
  drop_direction x y w h zone = Center <-> zone * w * h <= m * 100.
Proof.
  intros x y w h zone Hw Hh m. unfold drop_direction. fold m.
  destruct (zone * w * h <=? m * 100) eqn:E.
  - apply Nat.leb_le in E. tauto.
  - apply Nat.leb_gt in E. split; [|lia]. intro H.
    destruct (m =? x * h); [discriminate|]. destruct (m =? (w - x) * h); [discriminate|].
    destruct (m =? y * w); discriminate.
Qed.

Theorem drop_edge_nearest : forall x y w h zone,
  0 < w -> 0 < h ->
  let l := x * h in let r := (w - x) * h in let t := y * w in let b := (h - y) * w in
  (drop_direction x y w h zone = Left -> l <= r /\ l <= t /\ l <= b) /\
  (drop_direction x y w h zone = Right -> r < l /\ r <= t /\ r <= b) /\
  (drop_direction x y w h zone = Up -> t < l /\ t < r /\ t <= b) /\
  (drop_direction x y w h zone = Down -> b < l /\ b < r /\ b < t).
Proof.
  intros x y w h zone Hw Hh l r t b. unfold drop_direction.
  fold l r t b.
  set (m := Nat.min (Nat.min l t) (Nat.min r b)).
  assert (Hm : m <= l /\ m <= t /\ m <= r /\ m <= b) by (unfold m; lia).
  assert (Hone : m = l \/ m = t \/ m = r \/ m = b) by (unfold m; lia).
  destruct (zone * w * h <=? m * 100); [repeat split; discriminate|].
  destruct (m =? l) eqn:El; [apply Nat.eqb_eq in El | apply Nat.eqb_neq in El].
  { repeat split; try discriminate; lia. }
  destruct (m =? r) eqn:Er; [apply Nat.eqb_eq in Er | apply Nat.eqb_neq in Er].
  { repeat split; try discriminate; lia. }
  destruct (m =? t) eqn:Et; [apply Nat.eqb_eq in Et | apply Nat.eqb_neq in Et].
  { repeat split; try discriminate; lia. }
  repeat split; try discriminate; lia.
Qed.
