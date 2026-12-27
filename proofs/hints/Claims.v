(* The claims on the labels of the keyboard hints (KH4, KH5, KH6). *)

From Stdlib Require Import List Arith Lia Bool Permutation.
Import ListNotations.
From Hints Require Import Model.

(* ---------- Prefixes ---------- *)

Lemma prefix_cons x a b : prefix (x :: a) (x :: b) <-> prefix a b.
Proof.
  split; intros [s H]; exists s; [now injection H | now rewrite H].
Qed.

Lemma prefix_head x y a b : prefix (x :: a) (y :: b) -> x = y.
Proof. intros [s H]; now injection H. Qed.

Lemma prefix_same_length a b : prefix a b -> length a = length b -> a = b.
Proof.
  intros [s ->] H; rewrite length_app in H.
  destruct s; [now rewrite app_nil_r | simpl in H; lia].
Qed.

Definition apart (a b : label) := ~ prefix a b /\ ~ prefix b a.

Lemma apart_heads x y a b : x <> y -> apart (x :: a) (y :: b).
Proof. intros H; split; intros P; apply prefix_head in P; congruence. Qed.

Lemma pf_app l1 l2 :
  prefix_free l1 -> prefix_free l2 ->
  (forall a b, In a l1 -> In b l2 -> apart a b) -> prefix_free (l1 ++ l2).
Proof.
  induction l1 as [|a l1 IH]; intros H1 H2 X; simpl; auto.
  inversion H1; subst; constructor.
  - apply Forall_app; split; auto.
    apply Forall_forall; intros b Hb; apply X; simpl; auto.
  - apply IH; auto; intros; apply X; simpl; auto.
Qed.

Lemma pf_map_cons x l : prefix_free l -> prefix_free (map (cons x) l).
Proof.
  induction 1; simpl; constructor; auto.
  rewrite Forall_map; eapply Forall_impl; [|eassumption].
  intros b [P Q]; split; rewrite prefix_cons; auto.
Qed.

(* Labels of one length that are different. *)
Lemma pf_same_length n l : NoDup l -> Forall (fun a => length a = n) l -> prefix_free l.
Proof.
  induction 1 as [|a l Na Nl IH]; intros F; [constructor|].
  inversion F as [|? ? Fa Fl]; subst; constructor; [|apply IH, Fl].
  apply Forall_forall; intros b Hb.
  assert (length b = length a) by (rewrite Forall_forall in Fl; rewrite Fl; auto).
  split; intros P; apply prefix_same_length in P; try lia; subst; contradiction.
Qed.

(* Blocks of labels, each with its own first key. *)
Lemma pf_blocks (f : nat -> key) (block : nat -> list label) ks :
  NoDup ks -> (forall i j, f i = f j -> i = j) ->
  (forall k, In k ks -> prefix_free (block k)) ->
  (forall k a, In k ks -> In a (block k) -> exists r, a = f k :: r) ->
  prefix_free (flat_map block ks).
Proof.
  induction 1 as [|k ks Nk Nks IH]; intros Inj P S; simpl; [constructor|].
  apply pf_app; [apply P; simpl; auto | apply IH; [exact Inj | intros; apply P; simpl; auto | intros; eapply S; simpl; eauto]|].
  intros a b Ha Hb; apply in_flat_map in Hb as [k' [Hk' Hb]].
  destruct (S k a) as [r ->]; simpl; auto.
  destruct (S k' b) as [r' ->]; simpl; auto.
  apply apart_heads; intros E; apply Inj in E; subst; auto.
Qed.

(* ---------- The nearest free key ---------- *)

Lemma nearest_none c free : nearest c free = None -> free = [].
Proof. destruct free; simpl; auto; destruct (nearest c free); [destruct (_ <? _)|]; discriminate. Qed.

(* The chosen key is free, and no free key is nearer to the cell (KH5). *)
Theorem nearest_is_nearest c free k :
  nearest c free = Some k -> In k free /\ forall m, In m free -> dist c k <= dist c m.
Proof.
  revert k; induction free as [|x free IH]; intros k H; simpl in H; [discriminate|].
  destruct (nearest c free) as [m|] eqn:E.
  - destruct (IH m eq_refl) as [Im Dm].
    destruct (dist c m <? dist c x) eqn:L; injection H as <-.
    + apply Nat.ltb_lt in L; split; simpl; auto.
      intros m' [<-|I]; [lia | auto].
    + apply Nat.ltb_ge in L; split; simpl; auto.
      intros m' [<-|I]; [lia | specialize (Dm m' I); lia].
  - apply nearest_none in E; subst; injection H as <-; split; simpl; auto.
    intros m [<-|[]]; lia.
Qed.

Lemma nearest_in c free k : nearest c free = Some k -> In k free.
Proof. intros H; now apply nearest_is_nearest in H. Qed.

(* ---------- The matching ---------- *)

Definition own (hs : list (nat * bool)) := map fst (filter snd hs).
Definition others (hs : list (nat * bool)) := length (filter (fun h => negb (snd h)) hs).

Lemma assign_length hs free : length (assign hs free) = length hs.
Proof.
  revert free; induction hs as [|[c []] hs IH]; intros free; simpl; auto.
  destruct (nearest c free); simpl; auto.
Qed.

Lemma own_true c hs : own ((c, true) :: hs) = c :: own hs. Proof. reflexivity. Qed.
Lemma own_false c hs : own ((c, false) :: hs) = own hs. Proof. reflexivity. Qed.
Lemma others_true c hs : others ((c, true) :: hs) = others hs. Proof. reflexivity. Qed.
Lemma others_false c hs : others ((c, false) :: hs) = S (others hs). Proof. reflexivity. Qed.

Lemma nodup_apart (a : nat) l1 l2 : NoDup (l1 ++ l2) -> In a l1 -> In a l2 -> False.
Proof.
  intros N I1 I2; apply in_split in I2 as [m1 [m2 ->]].
  rewrite app_assoc in N; apply NoDup_remove_2 in N.
  apply N, in_or_app; left; apply in_or_app; auto.
Qed.

Lemma nodup_remove x l : NoDup l -> NoDup (remove Nat.eq_dec x l).
Proof.
  induction 1 as [|a l Na Nl IH]; simpl; [constructor|].
  destruct (Nat.eq_dec x a); auto; constructor; auto.
  intros I; apply in_remove in I as [I _]; auto.
Qed.

Lemma length_remove x l : NoDup l -> In x l -> length (remove Nat.eq_dec x l) = length l - 1.
Proof.
  induction 1 as [|a l Na Nl IH]; intros H; [destruct H|]; destruct H as [E|I]; simpl.
  - subst a; destruct (Nat.eq_dec x x) as [_|]; [|congruence].
    rewrite notin_remove; auto; lia.
  - destruct (Nat.eq_dec x a) as [->|]; [contradiction|]; simpl.
    rewrite IH; auto; destruct l; [contradiction | simpl; lia].
Qed.

Lemma assign_nodup hs free :
  NoDup (own hs ++ free) -> others hs <= length free ->
  NoDup (assign hs free) /\ incl (assign hs free) (own hs ++ free).
Proof.
  revert free; induction hs as [|[c []] hs IH]; intros free N C;
    rewrite ?own_true, ?own_false, ?others_true, ?others_false in *; simpl assign.
  - split; [constructor | intros x []].
  - inversion N as [|? ? Nc N']; subst.
    destruct (IH free N' C) as [IN II]; split.
    + constructor; auto.
    + intros x [<-|I]; simpl; auto.
  - destruct (nearest c free) as [k|] eqn:E.
    2: { apply nearest_none in E; subst; simpl in C; lia. }
    apply nearest_in in E.
    assert (NoDup free) as Nf by (eapply NoDup_app_remove_l; eauto).
    assert (~ In k (own hs)) as Kk by (intros I; eapply nodup_apart; eauto).
    assert (NoDup (own hs ++ remove Nat.eq_dec k free)) as N'.
    { apply NoDup_app; [eapply NoDup_app_remove_r; eauto | apply nodup_remove; auto|].
      intros a Ha Hr; apply in_remove in Hr as [Hr _]; eapply nodup_apart; eauto. }
    assert (length (remove Nat.eq_dec k free) = length free - 1) by (apply length_remove; auto).
    destruct (IH _ N') as [IN II]; [lia|]; split.
    + constructor; auto; intros I; apply II in I.
      apply in_app_or in I as [I|I]; [contradiction|].
      apply in_remove in I as [_ []]; auto.
    + intros x [<-|I]; [apply in_or_app; auto|].
      apply II in I; apply in_app_or in I as [I|I]; apply in_or_app; auto.
      apply in_remove in I as [I _]; auto.
Qed.

Lemma existsb_in c l : existsb (Nat.eqb c) l = true <-> In c l.
Proof.
  rewrite existsb_exists; split.
  - intros [x [I E]]; apply Nat.eqb_eq in E; now subst.
  - intros I; exists c; rewrite Nat.eqb_refl; auto.
Qed.

Lemma owners_length seen cs : length (owners seen cs) = length cs.
Proof. revert seen; induction cs; simpl; auto. Qed.

Lemma own_owners cs seen :
  NoDup (own (combine cs (owners seen cs))) /\
  (forall x, In x (own (combine cs (owners seen cs))) <-> In x cs /\ ~ In x seen).
Proof.
  revert seen; induction cs as [|c cs IH]; intros seen; simpl.
  - split; [constructor | intros x; simpl; tauto].
  - destruct (IH (c :: seen)) as [N I].
    destruct (existsb (Nat.eqb c) seen) eqn:E; simpl.
    + apply existsb_in in E; split; auto; intros x; rewrite I; simpl; split.
      * intros [Hx Hs]; split; auto.
      * intros [[Ex|Hx] Hs]; [subst; contradiction|].
        split; auto; intros [Ex|Hs']; [subst; contradiction | auto].
    + assert (~ In c seen) by (intros H; apply existsb_in in H; congruence).
      unfold own in *; simpl; split.
      * constructor; auto; intros H'; apply I in H' as [_ H']; apply H'; left; auto.
      * intros x; simpl; rewrite I; simpl; split.
        -- intros [Ex|[Hx Hs]]; [subst; split; auto|].
           split; auto; intros Hs'; apply Hs; right; auto.
        -- intros [[Ex|Hx] Hs]; [left; auto|].
           destruct (Nat.eq_dec c x); [left; auto|].
           right; split; auto; intros [Ex|Hs']; auto.
Qed.

Lemma free0_spec cs x : In x (free0 cs) <-> x < keys /\ ~ In x cs.
Proof.
  unfold free0; rewrite filter_In, in_seq, negb_true_iff.
  split.
  - intros [Hx E]; split; [lia|]; intros I; apply existsb_in in I; congruence.
  - intros [Hx N]; split; [lia|]; destruct (existsb _ _) eqn:E; auto.
    apply existsb_in in E; contradiction.
Qed.

Lemma matching_nodup cs :
  length cs <= keys -> Forall (fun c => c < keys) cs ->
  NoDup (matching cs) /\ length (matching cs) = length cs.
Proof.
  intros L V; unfold matching.
  set (hs := combine cs (owners [] cs)).
  destruct (own_owners cs []) as [No Io].
  fold hs in No, Io.
  assert (NoDup (free0 cs)) as Nf by (apply NoDup_filter, seq_NoDup).
  assert (length (own hs) + length (free0 cs) = keys) as Count.
  { set (s := filter (fun k => existsb (Nat.eqb k) cs) (seq 0 keys)).
    assert (length s + length (free0 cs) = keys) as P.
    { unfold s, free0; rewrite filter_length, length_seq; reflexivity. }
    assert (length (own hs) = length s); [|lia].
    assert (forall x, In x (own hs) <-> In x s) as Same.
    { intros x; rewrite Io; unfold s; rewrite filter_In, in_seq, existsb_in.
      rewrite Forall_forall in V; split; [intros [I _]; split; auto; specialize (V x I); lia|].
      intros [_ I]; split; auto; intros []. }
    apply Nat.le_antisymm; apply NoDup_incl_length; auto;
      try (apply NoDup_filter, seq_NoDup); intros x; apply Same. }
  assert (length hs = length cs) as Lh by (unfold hs; rewrite length_combine, owners_length; lia).
  assert (others hs + length (own hs) = length cs) as Parts.
  { unfold others, own; rewrite length_map, <- Lh, Nat.add_comm.
    apply (filter_length snd hs). }
  destruct (assign_nodup hs (free0 cs)) as [N _].
  - apply NoDup_app; auto; intros a Ha Hf.
    apply Io in Ha as [Ha _]; apply free0_spec in Hf as [_ Hf]; auto.
  - lia.
  - split; auto; rewrite assign_length; auto.
Qed.

(* ---------- Lists ---------- *)

Lemma map_snd_combine {A B} (l1 : list A) (l2 : list B) :
  length l1 = length l2 -> map snd (combine l1 l2) = l2.
Proof. revert l2; induction l1; destruct l2; simpl; intros H; try discriminate; f_equal; auto. Qed.

Lemma map_fst_combine {A B} (l1 : list A) (l2 : list B) :
  length l1 = length l2 -> map fst (combine l1 l2) = l1.
Proof. revert l2; induction l1; destruct l2; simpl; intros H; try discriminate; f_equal; auto. Qed.

Lemma nth_error_combine' {A B} (l1 : list A) (l2 : list B) i a b :
  nth_error l1 i = Some a -> nth_error l2 i = Some b -> nth_error (combine l1 l2) i = Some (a, b).
Proof.
  revert l2 i; induction l1; destruct l2, i; simpl; intros H1 H2; try discriminate; auto.
  congruence.
Qed.

Lemma nodup_map_inj {A B} (f : A -> B) l :
  (forall x y, In x l -> In y l -> f x = f y -> x = y) -> NoDup l -> NoDup (map f l).
Proof.
  intros Inj N; induction N as [|a l Na Nl IH]; simpl; constructor.
  - intros I; apply in_map_iff in I as [y [E Iy]].
    assert (y = a) by (apply Inj; simpl; auto); subst; contradiction.
  - apply IH; intros; apply Inj; simpl; auto.
Qed.

Lemma map_flat_map' {A B C} (f : B -> C) (g : A -> list B) l :
  map f (flat_map g l) = flat_map (fun x => map f (g x)) l.
Proof. induction l; simpl; auto; rewrite map_app; f_equal; auto. Qed.

Lemma perm_flat_map {A B} (f g : A -> list B) l :
  (forall x, In x l -> Permutation (f x) (g x)) -> Permutation (flat_map f l) (flat_map g l).
Proof. induction l; simpl; auto; intros H; apply Permutation_app; auto. Qed.

Lemma filter_all {A} (f : A -> bool) l : (forall x, In x l -> f x = true) -> filter f l = l.
Proof. induction l; simpl; intros H; auto; rewrite H; simpl; auto; f_equal; auto. Qed.

Lemma filter_or {A} (p q : A -> bool) l :
  (forall x, p x = true -> q x = false) ->
  Permutation (filter p l ++ filter q l) (filter (fun x => p x || q x) l).
Proof.
  intros D; induction l as [|a l IH]; simpl; auto.
  destruct (p a) eqn:Pa; simpl.
  - rewrite (D a Pa); simpl; constructor; auto.
  - destruct (q a); simpl; auto.
    rewrite <- Permutation_middle; constructor; auto.
Qed.

(* The cells partition the elements. *)
Lemma cells_partition ks es :
  NoDup ks ->
  Permutation (flat_map (fun k => in_cell k es) ks)
              (filter (fun e => existsb (Nat.eqb (cell e)) ks) es).
Proof.
  induction 1 as [|k ks Nk Nks IH]; simpl.
  - induction es; simpl; auto.
  - unfold in_cell at 1; rewrite IH, filter_or.
    + apply Permutation_refl', filter_ext; intros e; reflexivity.
    + intros e E; apply Nat.eqb_eq in E; subst.
      destruct (existsb _ ks) eqn:I; auto; apply existsb_in in I; contradiction.
Qed.

(* ---------- The grid ---------- *)

Lemma number_length w i : length (number w i) = w.
Proof. revert i; induction w; simpl; auto. Qed.

Lemma number_inj w i j : i < keys ^ w -> j < keys ^ w -> number w i = number w j -> i = j.
Proof.
  revert i j; induction w as [|w IH]; intros i j Hi Hj E.
  - cbn in Hi, Hj; lia.
  - rewrite Nat.pow_succ_r' in Hi, Hj.
    assert (number (S w) i = i mod keys :: number w (i / keys)) as Ni by reflexivity.
    assert (number (S w) j = j mod keys :: number w (j / keys)) as Nj by reflexivity.
    rewrite Ni, Nj in E.
    pose proof (f_equal (hd 0) E) as Em; pose proof (f_equal (@tl nat) E) as Ed.
    cbn [hd tl] in Em, Ed.
    assert (i / keys = j / keys) as Ed'.
    { apply IH; auto; apply Nat.Div0.div_lt_upper_bound; lia. }
    rewrite (Nat.div_mod_eq i keys), (Nat.div_mod_eq j keys), Ed', Em; reflexivity.
Qed.

Lemma width_go_ge fuel len n : len <= width_go fuel len n.
Proof.
  revert len; induction fuel; intros len; simpl; auto.
  destruct (n <=? keys ^ len); auto; specialize (IHfuel (S len)); lia.
Qed.

Lemma width_go_fits fuel len n : n <= keys ^ (len + fuel) -> n <= keys ^ width_go fuel len n.
Proof.
  revert len; induction fuel; intros len H; simpl.
  - now rewrite Nat.add_0_r in H.
  - destruct (n <=? keys ^ len) eqn:E; [apply Nat.leb_le; auto|].
    apply IHfuel; now replace (S len + fuel) with (len + S fuel) by lia.
Qed.

Lemma width_fits n : n <= keys ^ width n.
Proof.
  apply width_go_fits.
  assert (n < keys ^ n) by (apply Nat.pow_gt_lin_r; unfold keys; lia).
  assert (keys ^ n <= keys ^ (1 + n)) by (apply Nat.pow_le_mono_r; unfold keys; lia).
  lia.
Qed.

Lemma width_pos n : 1 <= width n.
Proof. apply width_go_ge. Qed.

Lemma enum_fst w i es : map fst (enum_from w i es) = map id es.
Proof. revert i; induction es; simpl; auto; intros; f_equal; auto. Qed.

Lemma enum_snd w i es :
  map snd (enum_from w i es) = map (fun j => map G (number w j)) (seq i (length es)).
Proof. revert i; induction es; simpl; auto; intros; f_equal; auto. Qed.

Lemma map_G_inj a b : map G a = map G b -> a = b.
Proof. revert b; induction a; destruct b; simpl; intros H; try discriminate; auto.
  injection H as -> H; f_equal; auto. Qed.

Lemma enumerate_pf es : prefix_free (map snd (enumerate es)).
Proof.
  unfold enumerate; rewrite enum_snd.
  apply (pf_same_length (width (length es))).
  - apply nodup_map_inj; [|apply seq_NoDup].
    intros x y Ix Iy E; apply in_seq in Ix, Iy.
    apply map_G_inj in E.
    pose proof (width_fits (length es)).
    apply number_inj in E; auto; lia.
  - apply Forall_forall; intros a Ia; apply in_map_iff in Ia as [j [<- _]].
    rewrite length_map; apply number_length.
Qed.

Lemma valid_cell es : valid es -> Forall (fun c => c < keys) (map cell es).
Proof.
  intros V; rewrite Forall_map; eapply Forall_impl; [|exact V].
  intros [i p] F; unfold cell; simpl; destruct p; [unfold keys; lia | now inversion F].
Qed.

Lemma valid_inner es : valid es -> valid (map inner es).
Proof.
  intros V; unfold valid; rewrite Forall_map; eapply Forall_impl; [|exact V].
  intros [i p] F; simpl in *; destruct p; simpl; auto; now inversion F.
Qed.

Lemma valid_filter f es : valid es -> valid (filter f es).
Proof. intros V; unfold valid in *; rewrite Forall_forall in *; intros x I; apply filter_In in I; apply V, I. Qed.

Lemma one_cell_all es e : one_cell es = true -> In e es -> in_cell (cell e) es = es.
Proof.
  intros H I; unfold one_cell in H; rewrite forallb_forall in H.
  unfold in_cell; apply filter_all; intros x Ix.
  specialize (H x Ix); rewrite forallb_forall in H.
  exact (H e I).
Qed.

Lemma grid_small fuel es :
  length es <= keys ->
  grid fuel es = combine (map id es) (map (fun k => [G k]) (matching (map cell es))).
Proof. intros L; destruct fuel; simpl; rewrite (proj2 (Nat.leb_le _ _) L); auto. Qed.

Lemma grid_large f es :
  keys < length es ->
  grid (S f) es =
    if one_cell es then grid f (map inner es) else
    flat_map (fun k =>
      match in_cell k es with
      | [e] => [(id e, [G k])]
      | g => map (fun l => (fst l, G k :: snd l)) (grid f (map inner g))
      end) (seq 0 keys).
Proof. intros L; simpl; rewrite (proj2 (Nat.leb_gt _ _) L); auto. Qed.

Lemma grid_zero es : keys < length es -> grid 0 es = enumerate es.
Proof. intros L; simpl; rewrite (proj2 (Nat.leb_gt _ _) L); auto. Qed.

Lemma matching_length es : length es <= keys -> valid es ->
  length (map id es) = length (map (fun k => [G k]) (matching (map cell es))).
Proof.
  intros L V; rewrite !length_map.
  destruct (matching_nodup (map cell es)) as [_ E]; [rewrite length_map; auto | apply valid_cell, V |].
  rewrite E, length_map; auto.
Qed.

Lemma enum_head w i es x : 1 <= w -> In x (enum_from w i es) -> exists k r, snd x = G k :: r.
Proof.
  intros W; revert i; induction es as [|e es IH]; intros i I; [destruct I|].
  destruct I as [<-|I]; [|eapply IH; eauto].
  destruct w as [|w]; [lia|]; simpl; eauto.
Qed.

(* Each label is a key of the grid and more keys: a label is never empty. *)
Lemma grid_head fuel es x : In x (grid fuel es) -> exists k r, snd x = G k :: r.
Proof.
  revert es; induction fuel as [|f IH]; intros es I.
  all: destruct (Nat.le_gt_cases (length es) keys) as [L|L].
  1, 3: rewrite grid_small in I by auto; destruct x as [a b];
        apply in_combine_r, in_map_iff in I as [k [<- _]]; simpl; eauto.
  - rewrite grid_zero in I by auto; unfold enumerate in I.
    eapply enum_head; [apply width_pos | eauto].
  - rewrite grid_large in I by auto; destruct (one_cell es); [eapply IH; eauto|].
    apply in_flat_map in I as [k [_ I]].
    destruct (in_cell k es) as [|e [|e2 r]].
    + apply in_map_iff in I as [l [<- _]]; simpl; eauto.
    + destruct I as [<-|[]]; simpl; eauto.
    + apply in_map_iff in I as [l [<- _]]; simpl; eauto.
Qed.

(* The IDs of the labels are the IDs of the elements: each element has one
   label (KH5). *)
Theorem grid_complete fuel es : valid es -> Permutation (map fst (grid fuel es)) (map id es).
Proof.
  revert es; induction fuel as [|f IH]; intros es V.
  all: destruct (Nat.le_gt_cases (length es) keys) as [L|L].
  1, 3: rewrite grid_small, map_fst_combine by (auto using matching_length); auto.
  - rewrite grid_zero by auto; unfold enumerate; rewrite enum_fst; auto.
  - rewrite grid_large by auto; destruct (one_cell es).
    { rewrite IH by (apply valid_inner, V); rewrite map_map; apply Permutation_refl', map_ext; auto. }
    rewrite map_flat_map'.
    transitivity (flat_map (fun k => map id (in_cell k es)) (seq 0 keys)).
    + apply perm_flat_map; intros k _.
      destruct (in_cell k es) as [|e [|e2 r]] eqn:C.
      * rewrite grid_small by (simpl; unfold keys; lia); auto.
      * simpl; auto.
      * rewrite map_map; cbn [fst]; rewrite IH.
        -- rewrite map_map; apply Permutation_refl'; reflexivity.
        -- apply valid_inner; rewrite <- C; apply valid_filter, V.
    + rewrite <- map_flat_map'; apply Permutation_map.
      rewrite cells_partition by apply seq_NoDup.
      rewrite filter_all; auto; intros e Ie; apply existsb_in, in_seq.
      apply valid_cell in V; rewrite Forall_map, Forall_forall in V; specialize (V e Ie); lia.
Qed.

(* No label of the grid starts another one (KH6). *)
Theorem grid_prefix_free fuel es : valid es -> prefix_free (map snd (grid fuel es)).
Proof.
  revert es; induction fuel as [|f IH]; intros es V.
  all: destruct (Nat.le_gt_cases (length es) keys) as [L|L].
  1, 3: rewrite grid_small, map_snd_combine by (auto using matching_length);
        destruct (matching_nodup (map cell es)) as [N _];
        [rewrite length_map; auto | apply valid_cell, V |];
        apply (pf_same_length 1);
        [ apply nodup_map_inj; auto; intros x y _ _ E; now injection E
        | apply Forall_forall; intros a Ia; apply in_map_iff in Ia as [k [<- _]]; auto ].
  - rewrite grid_zero by auto; apply enumerate_pf.
  - rewrite grid_large by auto; destruct (one_cell es); [apply IH, valid_inner, V|].
    rewrite map_flat_map'; apply (pf_blocks G); [apply seq_NoDup | intros i j E; now injection E | |].
    + intros k _; destruct (in_cell k es) as [|e [|e2 r]] eqn:C.
      * rewrite grid_small by (simpl; unfold keys; lia); constructor.
      * repeat constructor.
      * rewrite map_map; cbn [snd]; rewrite <- (map_map snd (cons (G k))).
        apply pf_map_cons, IH, valid_inner; rewrite <- C; apply valid_filter, V.
    + intros k a _; destruct (in_cell k es) as [|e [|e2 r]].
      1, 3: intros Ia; apply in_map_iff in Ia as [l [<- Il]]; apply in_map_iff in Il as [l' [<- _]]; simpl; eauto.
      intros [<-|[]]; simpl; eauto.
Qed.

(* 30 elements or fewer: each label is one key (KH5). *)
Theorem grid_one_key fuel es x :
  length es <= keys -> In x (grid fuel es) -> length (snd x) = 1.
Proof.
  intros L I; rewrite grid_small in I by auto; destruct x as [a b].
  apply in_combine_r, in_map_iff in I as [k [<- _]]; auto.
Qed.

Lemma assign_owner hs free i c :
  nth_error hs i = Some (c, true) -> nth_error (assign hs free) i = Some c.
Proof.
  revert free i; induction hs as [|[c' []] hs IH]; intros free i H; destruct i; simpl in *;
    try discriminate; try (injection H as -> ; auto); auto.
  destruct (nearest c' free); simpl; auto.
Qed.

Lemma owners_at seen pre c post :
  nth_error (owners seen (pre ++ c :: post)) (length pre) =
  Some (negb (existsb (Nat.eqb c) (rev pre ++ seen))).
Proof.
  revert seen; induction pre as [|a pre IH]; intros seen; simpl; auto.
  rewrite IH, <- app_assoc; auto.
Qed.

(* 30 elements or fewer: the element of the highest priority in its cell
   has the key of its cell (KH5). *)
Theorem grid_owner fuel es pre e post :
  length es <= keys -> es = pre ++ e :: post -> Forall (fun x => cell x <> cell e) pre ->
  In (id e, [G (cell e)]) (grid fuel es).
Proof.
  intros L -> F; rewrite grid_small by auto.
  apply nth_error_In with (n := length pre), nth_error_combine'.
  - rewrite nth_error_map, nth_error_app2, Nat.sub_diag; auto.
  - rewrite nth_error_map; unfold matching; rewrite (assign_owner _ _ _ (cell e)); [reflexivity|].
    rewrite map_app; cbn [map]; apply nth_error_combine'.
    + rewrite nth_error_app2; rewrite length_map; [rewrite Nat.sub_diag; auto | lia].
    + replace (length pre) with (length (map cell pre)) by apply length_map.
      rewrite owners_at, app_nil_r.
      destruct (existsb _ _) eqn:E; auto.
      apply existsb_in, in_rev, in_map_iff in E as [x [Ex Ix]].
      rewrite Forall_forall in F; now apply F in Ix.
Qed.

(* An element alone in its cell has the key of its cell (KH5). *)
Theorem grid_alone f es e :
  valid es -> In e es -> in_cell (cell e) es = [e] -> In (id e, [G (cell e)]) (grid (S f) es).
Proof.
  intros V I C.
  destruct (Nat.le_gt_cases (length es) keys) as [L|L].
  - apply in_split in I as [pre [post E]]; apply (grid_owner _ _ pre e post L E).
    apply Forall_forall; intros x Ix Ex; subst es.
    unfold in_cell in C; rewrite filter_app in C; simpl in C; rewrite Nat.eqb_refl in C.
    assert (In x (filter (fun y => cell y =? cell e) pre)) as Fx
      by (apply filter_In; split; auto; apply Nat.eqb_eq; auto).
    destruct (filter _ pre); [destruct Fx | simpl in C; injection C as _ C].
    destruct l; discriminate.
  - rewrite grid_large by auto.
    destruct (one_cell es) eqn:O.
    { apply (one_cell_all _ e) in O; auto; rewrite O in C; subst; simpl in L; unfold keys in L; lia. }
    apply in_flat_map; exists (cell e); split.
    + apply in_seq; apply valid_cell in V; rewrite Forall_map, Forall_forall in V; specialize (V e I); lia.
    + rewrite C; simpl; auto.
Qed.

(* More than 30 elements in more than one cell: the first key of a label is
   the key of the cell of its element (KH5). *)
Theorem grid_first_key f es x :
  valid es -> keys < length es -> one_cell es = false -> In x (grid (S f) es) ->
  exists e, In e es /\ fst x = id e /\ exists r, snd x = G (cell e) :: r.
Proof.
  intros V L O I; rewrite grid_large, O in I by auto.
  apply in_flat_map in I as [k [_ I]].
  assert (forall e, In e (in_cell k es) -> In e es /\ cell e = k) as Cell.
  { intros e Ie; apply filter_In in Ie as [Ie E]; apply Nat.eqb_eq in E; auto. }
  destruct (in_cell k es) as [|e [|e2 r]] eqn:C.
  - rewrite grid_small in I by (simpl; unfold keys; lia); destruct I.
  - destruct I as [<-|[]]; destruct (Cell e) as [Ie Ce]; simpl; auto.
    exists e; rewrite Ce; eauto.
  - apply in_map_iff in I as [l [<- Il]].
    assert (In (fst l) (map id (map inner (e :: e2 :: r)))) as Il'.
    { eapply Permutation_in; [apply grid_complete|apply in_map; eauto].
      apply valid_inner; rewrite <- C; apply valid_filter, V. }
    rewrite map_map in Il'; apply in_map_iff in Il' as [e' [Ee' Ie']].
    destruct (Cell e') as [Ie'' Ce']; auto.
    exists e'; simpl; split; auto; split; [rewrite <- Ee'; auto | rewrite Ce'; eauto].
Qed.

(* ---------- The tabs (KH4) ---------- *)

Lemma tabs_from_nth s ts i :
  nth_error (tabs_from s ts) i = option_map (fun e => (id e, [D (s + i)])) (nth_error ts i).
Proof.
  revert s i; induction ts as [|e ts IH]; intros s i; destruct i; simpl; rewrite ?Nat.add_0_r; auto.
  rewrite IH, Nat.add_succ_r; reflexivity.
Qed.

(* 10 tabs or fewer: the tab i, in the order of reading, has the digit i
   (KH4). *)
Theorem tabs_few ps i e :
  length (concat (tab_panes ps)) <= digits -> nth_error (concat (tab_panes ps)) i = Some e ->
  nth_error (fst (tab_labels ps)) i = Some (id e, [D i]).
Proof.
  intros L N; unfold tab_labels; rewrite (proj2 (Nat.leb_le _ _) L); simpl.
  rewrite tabs_from_nth, N; auto.
Qed.

Lemma panes_from_incl s ps j p :
  nth_error ps j = Some p -> incl (fst (pane_labels (s + j) p)) (fst (panes_from s ps)).
Proof.
  revert s j; induction ps as [|q ps IH]; intros s j N; destruct j; simpl in *; try discriminate.
  - injection N as ->; rewrite Nat.add_0_r; apply incl_appl, incl_refl.
  - replace (s + S j) with (S s + j) by lia; apply incl_appr; auto.
Qed.

Lemma many_labels ps :
  digits < length (concat (tab_panes ps)) -> tab_labels ps = panes_from 0 (tab_panes ps).
Proof. intros L; unfold tab_labels; rewrite (proj2 (Nat.leb_gt _ _) L); auto. Qed.

(* More than 10 tabs: the tab of a pane with one tab has the digit of its
   pane (KH4). *)
Theorem tabs_alone ps j e :
  digits < length (concat (tab_panes ps)) -> j < digits ->
  nth_error (tab_panes ps) j = Some [e] -> In (id e, [D j]) (fst (tab_labels ps)).
Proof.
  intros L J N; rewrite many_labels by auto.
  apply (panes_from_incl 0 _ j _ N); rewrite Nat.add_0_l; unfold pane_labels.
  rewrite (proj2 (Nat.leb_gt _ _) J); simpl; auto.
Qed.

Lemma tabs_in_nth j s p i :
  nth_error (tabs_in j s p) i = option_map (fun e => (id e, [D j; D (s + i)])) (nth_error p i).
Proof.
  revert s i; induction p as [|e p IH]; intros s i; destruct i; simpl; rewrite ?Nat.add_0_r; auto.
  rewrite IH, Nat.add_succ_r; reflexivity.
Qed.

(* More than 10 tabs: a tab of a pane with more tabs has the digit of its
   pane, then the digit of its place (KH4). *)
Theorem tabs_in_pane ps j p t e :
  digits < length (concat (tab_panes ps)) -> j < digits -> t < digits ->
  nth_error (tab_panes ps) j = Some p -> 2 <= length p -> nth_error p t = Some e ->
  In (id e, [D j; D t]) (fst (tab_labels ps)).
Proof.
  intros L J T N P E; rewrite many_labels by auto.
  apply (panes_from_incl 0 _ j _ N); rewrite Nat.add_0_l; unfold pane_labels.
  rewrite (proj2 (Nat.leb_gt _ _) J).
  assert (fst (match p with [e0] => ([(id e0, [D j])], []) | _ => (tabs_in j 0 (firstn digits p), skipn digits p) end)
          = tabs_in j 0 (firstn digits p)) as ->.
  { destruct p as [|a [|b r]]; simpl in P; try lia; auto. }
  apply nth_error_In with (n := t); rewrite tabs_in_nth, nth_error_firstn.
  rewrite (proj2 (Nat.ltb_lt _ _) T), E; auto.
Qed.

Lemma tabs_in_head j s l a : In a (tabs_in j s l) -> exists r, snd a = D j :: r.
Proof. revert s; induction l; simpl; intros s I; [destruct I|]; destruct I as [<-|I]; simpl; eauto. Qed.

Lemma tabs_in_snd j s l : map snd (tabs_in j s l) = map (fun t => [D j; D t]) (seq s (length l)).
Proof. revert s; induction l; simpl; auto; intros; f_equal; auto. Qed.

Lemma tabs_in_fst j s l : map fst (tabs_in j s l) = map id l.
Proof. revert s; induction l; simpl; auto; intros; f_equal; auto. Qed.

Lemma tabs_from_head s l a : In a (tabs_from s l) -> exists j r, snd a = D j :: r.
Proof. revert s; induction l; simpl; intros s I; [destruct I|]; destruct I as [<-|I]; simpl; eauto. Qed.

Lemma tabs_from_snd s l : map snd (tabs_from s l) = map (fun i => [D i]) (seq s (length l)).
Proof. revert s; induction l; simpl; auto; intros; f_equal; auto. Qed.

Lemma tabs_from_fst s l : map fst (tabs_from s l) = map id l.
Proof. revert s; induction l; simpl; auto; intros; f_equal; auto. Qed.

Lemma tab_heads_pane j p a : In a (fst (pane_labels j p)) -> exists r, snd a = D j :: r.
Proof.
  unfold pane_labels; destruct (digits <=? j); cbn [fst snd]; [intros []|].
  destruct p as [|e [|e2 r]]; cbn [fst snd].
  - intros [].
  - intros [<-|[]]; simpl; eauto.
  - apply tabs_in_head.
Qed.

Lemma pane_pf j p : prefix_free (map snd (fst (pane_labels j p))).
Proof.
  unfold pane_labels; destruct (digits <=? j); cbn [fst snd]; [constructor|].
  destruct p as [|e [|e2 r]]; cbn [fst snd]; [constructor | repeat constructor|].
  apply (pf_same_length 2).
  - rewrite tabs_in_snd; apply nodup_map_inj; [|apply seq_NoDup].
    intros x y _ _ E; now injection E.
  - rewrite tabs_in_snd, Forall_map; apply Forall_forall; auto.
Qed.

Lemma panes_pf s ps :
  prefix_free (map snd (fst (panes_from s ps))) /\
  forall a, In a (fst (panes_from s ps)) -> exists j r, s <= j /\ snd a = D j :: r.
Proof.
  revert s; induction ps as [|p ps IH]; intros s; simpl; [split; [constructor | intros _ []]|].
  destruct (IH (S s)) as [P H]; rewrite map_app; split.
  - apply pf_app; auto using pane_pf.
    intros a b Ia Ib; apply in_map_iff in Ia as [x [<- Ix]], Ib as [y [<- Iy]].
    destruct (tab_heads_pane _ _ _ Ix) as [r ->], (H y Iy) as [j [r' [J ->]]].
    apply apart_heads; intros E; injection E; lia.
  - intros a I; apply in_app_or in I as [I|I].
    + destruct (tab_heads_pane _ _ _ I) as [r E]; eauto.
    + destruct (H a I) as [j [r [J E]]]; exists j, r; split; auto; lia.
Qed.

Lemma tab_labels_heads ps a : In a (fst (tab_labels ps)) -> exists j r, snd a = D j :: r.
Proof.
  unfold tab_labels; destruct (_ <=? _); simpl.
  - apply tabs_from_head.
  - intros I; destruct (proj2 (panes_pf 0 _) a I) as [j [r [_ E]]]; eauto.
Qed.

(* No label of a tab starts another one (KH6). *)
Theorem tabs_prefix_free ps : prefix_free (map snd (fst (tab_labels ps))).
Proof.
  unfold tab_labels; destruct (_ <=? _); simpl; [|apply panes_pf].
  apply (pf_same_length 1).
  - rewrite tabs_from_snd; apply nodup_map_inj; [|apply seq_NoDup]; intros x y _ _ E; now injection E.
  - rewrite tabs_from_snd, Forall_map; apply Forall_forall; auto.
Qed.

Lemma pane_parts j p : map fst (fst (pane_labels j p)) ++ map id (snd (pane_labels j p)) = map id p.
Proof.
  unfold pane_labels; destruct (digits <=? j); cbn [fst snd]; auto.
  destruct p as [|e [|e2 r]]; cbn [fst snd]; auto.
  rewrite tabs_in_fst, <- map_app, firstn_skipn; auto.
Qed.

(* Each tab has a digit label, or goes to the letters (KH4). *)
Theorem tabs_complete ps :
  Permutation (map fst (fst (tab_labels ps)) ++ map id (snd (tab_labels ps)))
              (map id (concat (tab_panes ps))).
Proof.
  unfold tab_labels; destruct (_ <=? _); simpl.
  - rewrite app_nil_r, tabs_from_fst; auto.
  - generalize 0; generalize (tab_panes ps); intros qs.
    induction qs as [|p qs IH]; intros s; simpl; auto.
    rewrite !map_app.
    transitivity ((map fst (fst (pane_labels s p)) ++ map id (snd (pane_labels s p))) ++
                  (map fst (fst (panes_from (S s) qs)) ++ map id (snd (panes_from (S s) qs)))).
    + rewrite <- !app_assoc; apply Permutation_app_head.
      rewrite !app_assoc; apply Permutation_app_tail, Permutation_app_comm.
    + rewrite pane_parts; apply Permutation_app_head, IH.
Qed.

Lemma tabs_rest_incl ps : incl (snd (tab_labels ps)) (concat (tab_panes ps)).
Proof.
  unfold tab_labels; destruct (_ <=? _); simpl; [intros _ []|].
  generalize 0; generalize (tab_panes ps); intros qs.
  induction qs as [|p qs IH]; intros s; simpl; [intros _ []|].
  apply incl_app; [|apply incl_appr, IH].
  apply incl_appl; unfold pane_labels; destruct (digits <=? s); cbn [fst snd]; [apply incl_refl|].
  destruct p as [|e [|e2 r]]; cbn [fst snd]; [intros _ [] | intros _ [] |].
  intros x I; rewrite <- (firstn_skipn digits (e :: e2 :: r)); apply in_or_app; auto.
Qed.

(* ---------- All labels ---------- *)

Lemma valid_app es1 es2 : valid es1 -> valid es2 -> valid (es1 ++ es2).
Proof. intros; apply Forall_app; auto. Qed.

(* The labels of the hints: no label starts another one, and a label of
   digits never starts a label of letters (KH6). *)
Theorem hints_prefix_free ps others :
  valid (concat (tab_panes ps)) -> valid others -> prefix_free (map snd (hints ps others)).
Proof.
  intros Vt Vo; unfold hints; rewrite map_app.
  assert (valid (snd (tab_labels ps) ++ others)) as V.
  { apply valid_app; auto; unfold valid in *; rewrite Forall_forall in *.
    intros x I; apply Vt, tabs_rest_incl, I. }
  apply pf_app; [apply tabs_prefix_free | apply grid_prefix_free, V|].
  intros a b Ia Ib; apply in_map_iff in Ia as [x [<- Ix]], Ib as [y [<- Iy]].
  destruct (tab_labels_heads _ _ Ix) as [j [r ->]], (grid_head _ _ _ Iy) as [k [r' ->]].
  apply apart_heads; discriminate.
Qed.

(* Each element has one hint (KH3, KH4, KH5). *)
Theorem hints_complete ps others :
  valid (concat (tab_panes ps)) -> valid others ->
  Permutation (map fst (hints ps others)) (map id (concat (tab_panes ps) ++ others)).
Proof.
  intros Vt Vo; unfold hints; rewrite map_app.
  assert (valid (snd (tab_labels ps) ++ others)) as V.
  { apply valid_app; auto; unfold valid in *; rewrite Forall_forall in *.
    intros x I; apply Vt, tabs_rest_incl, I. }
  rewrite grid_complete by exact V; rewrite !map_app, app_assoc.
  apply Permutation_app_tail, tabs_complete.
Qed.

(* ---------- Examples at the boundaries ---------- *)

(* The distance counts rows and columns of the key grid. *)
Example dist_keys : dist 0 10 = 1 /\ dist 0 1 = 1 /\ dist 0 11 = 2 /\ dist 9 29 = 4 /\ dist 20 9 = 85.
Proof. vm_compute; auto. Qed.

(* Of the nearest free keys, the first one. *)
Example nearest_first : nearest 21 [10; 11; 20; 22] = Some 11 /\ nearest 21 [0; 10] = Some 10.
Proof. vm_compute; auto. Qed.

(* Two elements in the cell of X and one in the cell of A: the first one
   has X, the second one the free key nearest to X (S), A keeps A. *)
Example two_in_x : grid depth [(1, [21; 0]); (2, [21; 5]); (3, [10])] = [(1, [G 21]); (2, [G 11]); (3, [G 10])].
Proof. vm_compute; reflexivity. Qed.

(* 31 elements: the cell with two elements is the first key of both. *)
Example thirty_one :
  skipn 29 (grid depth (map (fun i => (i, [i])) (seq 0 29) ++ [(100, [29; 3]); (101, [29; 4])]))
  = [(100, [G 29; G 3]); (101, [G 29; G 4])].
Proof. vm_compute; reflexivity. Qed.

(* 30 elements: one key each, also when they are all in one cell. *)
Example thirty_one_cell : forallb (fun x => length (snd x) =? 1) (grid depth (map (fun i => (i, [7])) (seq 0 30))) = true.
Proof. vm_compute; reflexivity. Qed.

(* An element without a path is in the first cell. *)
Example no_path : grid depth [(1, [])] = [(1, [G 0])].
Proof. reflexivity. Qed.

(* 11 tabs and a pane without tabs: the pane without tabs gets no digit. *)
Example empty_pane :
  firstn 2 (fst (tab_labels [[(1, [])]; []; map (fun i => (10 + i, [])) (seq 0 10)])) =
  [(1, [D 0]); (10, [D 1; D 0])].
Proof. reflexivity. Qed.

(* Three tabs in two panes (and a pane without tabs): 1, 2, 3. *)
Example three_tabs : tab_labels [[(1, []); (2, [])]; []; [(3, [])]] = ([(1, [D 0]); (2, [D 1]); (3, [D 2])], []).
Proof. reflexivity. Qed.

(* 11 tabs in two panes: the pane of one tab has its digit; the eleventh
   tab of the other pane goes to the letters. *)
Example eleven_tabs :
  tab_labels [[(1, [])]; map (fun i => (10 + i, [])) (seq 0 11)] =
  ((1, [D 0]) :: map (fun i => (10 + i, [D 1; D i])) (seq 0 10), [(20, [])]).
Proof. reflexivity. Qed.

(* 11 panes of one tab: the eleventh tab goes to the letters. *)
Example eleven_panes :
  snd (tab_labels (map (fun i => [(i, [])]) (seq 0 11))) = [(10, [])].
Proof. reflexivity. Qed.
