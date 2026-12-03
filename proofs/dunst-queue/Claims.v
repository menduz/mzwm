From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From DunstQueue Require Import Model.

(* How many notifications of l have the property f. A step keeps a property
   of all notifications when it does not raise the count of the others. *)
Definition cnt (f : notif -> bool) (l : list notif) : nat := length (filter f l).

Lemma cnt_app f a b : cnt f (a ++ b) = cnt f a + cnt f b.
Proof. unfold cnt. now rewrite filter_app, length_app. Qed.

Lemma cnt_cons f x l : cnt f (x :: l) = (if f x then 1 else 0) + cnt f l.
Proof. unfold cnt; simpl. now destruct (f x). Qed.

Lemma cnt_nil f : cnt f [] = 0.
Proof. reflexivity. Qed.

(* Counts as sums of (if f x then 1 else 0) and counts of variables. *)
Ltac norm := repeat (rewrite ?cnt_cons, ?cnt_nil, ?cnt_app in *).

Lemma cnt_insert f n l : cnt f (insert n l) = cnt f (n :: l).
Proof.
  induction l as [|x r IH]; [reflexivity|]. simpl insert.
  destruct (before x n); rewrite ?cnt_cons, ?IH, ?cnt_cons; destruct (f x), (f n); lia.
Qed.

Lemma cnt_push c f h n : cnt f (push c h n) <= cnt f h + cnt f [n].
Proof.
  unfold push. destruct (_ && _); rewrite cnt_app; [|lia].
  destruct h as [|x h]; [simpl; lia|]. cbn [tl]. rewrite (cnt_cons f x h). destruct (f x); lia.
Qed.

Lemma cnt_map2 f1 f2 g l : (forall n, f1 (g n) = true -> f2 n = true) ->
  cnt f1 (map g l) <= cnt f2 l.
Proof.
  intros H. induction l as [|x r IH]; [reflexivity|]. simpl. rewrite !cnt_cons.
  destruct (f1 (g x)) eqn:E; [rewrite (H _ E)|destruct (f2 x)]; lia.
Qed.

Lemma cnt_map f g l : (forall n, f (g n) = true -> f n = true) -> cnt f (map g l) <= cnt f l.
Proof. apply cnt_map2. Qed.

Lemma cnt_le f1 f2 l : (forall n, f1 n = true -> f2 n = true) -> cnt f1 l <= cnt f2 l.
Proof. intros H. rewrite <- (map_id l) at 1. now apply cnt_map2. Qed.

Lemma cnt_zero f l n : cnt f l = 0 -> In n l -> f n = false.
Proof.
  induction l as [|x r IH]; intros H I; [destruct I|]. rewrite cnt_cons in H.
  destruct I as [<-|I]; destruct (f x) eqn:E; try lia; auto.
Qed.

Lemma cnt_filter f g l : cnt f (filter g l) <= cnt f l.
Proof.
  induction l as [|x r IH]; [reflexivity|]. simpl. destruct (g x); rewrite ?cnt_cons;
  destruct (f x); lia.
Qed.

(* f does not appear by a run of the scripts. *)
Definition mono (p : policy) (f : notif -> bool) : Prop :=
  forall now n, f (run_script p now n) = true -> f n = true.

Lemma cnt_run p f now n : mono p f -> cnt f [run_script p now n] <= cnt f [n].
Proof.
  intros H. rewrite !cnt_cons. destruct (f (run_script p now n)) eqn:E;
  [rewrite (H _ _ E)|]; destruct (f n); simpl; lia.
Qed.

Lemma scan_cnt c pz now f : forall d w h d' w' h',
  scan c pz now d w h = (d', w', h') ->
  cnt f d' + cnt f w' + cnt f h' <= cnt f d + cnt f w + cnt f h.
Proof.
  induction d as [|n r IH]; intros w h d' w' h' E; simpl in E.
  - inversion E; subst. lia.
  - destruct (locked n).
    + destruct (scan c pz now r w h) as [[d1 w1] h1] eqn:E1. inversion E; subst.
      specialize (IH _ _ _ _ _ E1). norm. lia.
    + destruct (finished now n).
      * specialize (IH _ _ _ _ _ E). pose proof (cnt_push c f h n).
        norm. lia.
      * destruct (ready pz n).
        -- destruct (scan c pz now r w h) as [[d1 w1] h1] eqn:E1. inversion E; subst.
           specialize (IH _ _ _ _ _ E1). norm. lia.
        -- specialize (IH _ _ _ _ _ E). rewrite cnt_insert in IH. norm. lia.
Qed.

Lemma fill_cnt p c pz now f : mono p f -> forall w d w' d',
  fill p c pz now w d = (w', d') -> cnt f w' + cnt f d' <= cnt f w + cnt f d.
Proof.
  intros M. induction w as [|n r IH]; intros d w' d' E; simpl in E.
  - inversion E; subst. simpl. lia.
  - destruct (length d <? limit c).
    + destruct (ready pz n).
      * specialize (IH _ _ _ E). rewrite cnt_insert in IH.
        pose proof (cnt_run p f now n M). norm. lia.
      * destruct (fill p c pz now r d) as [w1 d1] eqn:E1. inversion E; subst.
        specialize (IH _ _ _ E1). norm. lia.
    + inversion E; subst. lia.
Qed.

Lemma split_ready_cnt f pz : forall l x r,
  split_ready pz l = Some (x, r) -> cnt f l = cnt f (x :: r).
Proof.
  induction l as [|y l IH]; intros x r E; simpl in E; [discriminate|].
  destruct (ready pz y).
  - now inversion E.
  - destruct (split_ready pz l) as [[z r']|] eqn:E1; [|discriminate].
    inversion E; subst. rewrite cnt_cons, (IH _ _ eq_refl). norm. lia.
Qed.

Lemma pick_cnt f dr pz l x r : pick dr pz l = Some (x, r) -> cnt f l = cnt f (x :: r).
Proof.
  destruct dr; simpl.
  - destruct l as [|y l]; [discriminate|]. destruct (ready pz y); [|discriminate].
    intros E. now inversion E.
  - apply split_ready_cnt.
Qed.

Lemma last_cnt f d x : d <> [] -> cnt f d = cnt f (removelast d) + cnt f [last d x].
Proof. intros H. rewrite <- cnt_app. now rewrite <- app_removelast_last. Qed.

Lemma seep_cnt p pz now f : mono p f -> forall fuel w d w' d',
  seep p pz now fuel w d = (w', d') -> cnt f w' + cnt f d' <= cnt f w + cnt f d.
Proof.
  intros M. induction fuel as [|fuel IH]; intros w d w' d' E; simpl in E.
  - inversion E; subst. lia.
  - destruct (pick (seep_dir p) pz w) as [[x r]|] eqn:P; [|inversion E; subst; lia].
    destruct d as [|y d0] eqn:D; [inversion E; subst; lia|]. rewrite <- D in *.
    destruct (before x (last d x)); [|inversion E; subst; lia].
    specialize (IH _ _ _ _ E). rewrite !cnt_insert in IH.
    rewrite (pick_cnt f _ _ _ _ _ P), (last_cnt f d x) by (subst; discriminate).
    pose proof (cnt_run p f now x M). norm. lia.
Qed.

Lemma update_cnt p c now f s : mono p f -> cnt f (all (update p c now s)) <= cnt f (all s).
Proof.
  intros M. unfold update, all.
  destruct (scan c (pause s) now (displayed s) (waiting s) (history s)) as [[d1 w1] h1] eqn:E1.
  destruct (fill p c (pause s) now w1 d1) as [w2 d2] eqn:E2.
  apply scan_cnt with (f := f) in E1. apply (fill_cnt _ _ _ _ _ M) in E2.
  destruct (length d2 =? limit c).
  - destruct (seep p (pause s) now _ w2 d2) as [w3 d3] eqn:E3.
    apply (seep_cnt _ _ _ _ M) in E3. simpl. rewrite !cnt_app. lia.
  - simpl. rewrite !cnt_app. lia.
Qed.

Lemma update_fields p c now s :
  next (update p c now s) = next s /\ pause (update p c now s) = pause s /\
  menu (update p c now s) = menu s.
Proof.
  unfold update. destruct (scan _ _ _ _ _ _) as [[d1 w1] h1].
  destruct (fill _ _ _ _ _ _) as [w2 d2]. destruct (_ =? _); [destruct (seep _ _ _ _ _ _)|];
  repeat split.
Qed.

Lemma take_cnt f i : forall l o r, take i l = (o, r) ->
  cnt f l = cnt f r + match o with Some x => cnt f [x] | None => 0 end.
Proof.
  induction l as [|x l IH]; intros o r E; simpl in E.
  - inversion E; subst. reflexivity.
  - destruct (id x =? i).
    + inversion E; subst. norm. lia.
    + destruct (take i l) as [o1 r1] eqn:E1. inversion E; subst.
      rewrite cnt_cons, (IH _ _ eq_refl). norm. lia.
Qed.

Lemma close_cnt c i f s : cnt f (all (close c i s)) <= cnt f (all s).
Proof.
  unfold close, all.
  destruct (take i (displayed s)) as [od d] eqn:Ed.
  destruct (take i (waiting s)) as [ow w] eqn:Ew.
  apply (take_cnt f) in Ed, Ew. simpl. rewrite !cnt_app in *.
  destruct ow as [x|]; [|destruct od as [x|]];
  try pose proof (cnt_push c f (history s) x); lia.
Qed.

Lemma cnt_rev f l : cnt f (rev l) = cnt f l.
Proof.
  induction l as [|x r IH]; [reflexivity|]. cbn [rev]. rewrite cnt_app, IH. norm. lia.
Qed.

(* A change of the notifications that keeps f. *)
Definition keeps (f : notif -> bool) (g : notif -> notif) := forall n, f (g n) = true -> f n = true.

Lemma pop_cnt f s :
  keeps f (fun n => Notif (id n) (urg n) (ovr n) (start n) 0 (base n) (scripts n)
                          (runs n) (ran n) (locked n)) ->
  cnt f (all (pop s)) <= cnt f (all s).
Proof.
  intros K. unfold pop, all.
  destruct (rev (history s)) as [|n r] eqn:E; [lia|]. cbn [waiting displayed history].
  assert (H : history s = rev r ++ [n])
    by (rewrite <- (rev_involutive (history s)), E; reflexivity).
  rewrite H, !cnt_app, cnt_insert, cnt_rev. norm. specialize (K n).
  destruct (f n), (f (Notif _ _ _ _ _ _ _ _ _ _)); try lia.
Qed.

(* ---------------------------------------------------------------------- *)
(* Unique IDs (D-1). *)

Definition idf (i : nat) (n : notif) : bool := id n =? i.

Definition ids_ok (s : state) : Prop :=
  forall i, cnt (idf i) (all s) <= 1 /\ (next s < i -> cnt (idf i) (all s) = 0).

Lemma mono_idf p i : mono p (idf i).
Proof. intros now n. auto. Qed.

Lemma ids_ok_less s s' : next s' = next s ->
  (forall i, cnt (idf i) (all s') <= cnt (idf i) (all s)) -> ids_ok s -> ids_ok s'.
Proof. intros N L H i. specialize (H i). specialize (L i). rewrite N. lia. Qed.

Lemma replace_some p now sh n f : forall l l', replace_in p now sh n l = Some l' ->
  exists x, id x = id n /\
    cnt f l' + cnt f [x] = cnt f l + cnt f [if sh then run_script p now n else n].
Proof.
  induction l as [|x r IH]; intros l' E; simpl in E; [discriminate|].
  destruct (id x =? id n) eqn:X.
  - inversion E; subst. exists x. split; [now apply Nat.eqb_eq|]. norm. lia.
  - destruct (replace_in p now sh n r) as [r'|] eqn:E1; [|discriminate].
    inversion E; subst. destruct (IH _ eq_refl) as [y [Y C]].
    exists y. split; [exact Y|]. norm. lia.
Qed.

Lemma replace_none p now sh n : forall l, replace_in p now sh n l = None ->
  cnt (idf (id n)) l = 0.
Proof.
  induction l as [|x r IH]; intros E; simpl in E; [reflexivity|].
  destruct (id x =? id n) eqn:X; [discriminate|].
  destruct (replace_in p now sh n r); [discriminate|]. rewrite cnt_cons. unfold idf at 1.
  rewrite X. now rewrite IH.
Qed.

Lemma replace_ids p now sh n l l' i : replace_in p now sh n l = Some l' ->
  cnt (idf i) l' = cnt (idf i) l.
Proof.
  intros E. destruct (replace_some p now sh n (idf i) _ _ E) as [x [X C]].
  rewrite !cnt_cons in C. unfold idf in *. rewrite X in C. destruct sh; simpl in C; lia.
Qed.

Lemma filter_ids r h : cnt (idf r) (filter (fun x => negb (id x =? r)) h) = 0.
Proof.
  induction h as [|x h IH]; [reflexivity|]. simpl.
  destruct (id x =? r) eqn:X; simpl; [exact IH|]. rewrite cnt_cons. unfold idf at 1.
  now rewrite X.
Qed.

Lemma notify_ids p now r u o t k s : bump_unknown p = true -> ids_ok s ->
  ids_ok (notify p now r u o t k s).
Proof.
  intros B H. unfold notify. destruct (r =? 0).
  - intros i. unfold all; cbn [waiting displayed history next].
    rewrite !cnt_app, cnt_insert, cnt_cons.
    change (idf i (fresh (S (next s)) u o t now k)) with (S (next s) =? i).
    destruct (H (S (next s))) as [_ Z]. destruct (H i) as [A B'].
    unfold all in Z, A, B'. rewrite !cnt_app in Z, A, B'. specialize (Z (Nat.lt_succ_diag_r _)).
    destruct (S (next s) =? i) eqn:E; [apply Nat.eqb_eq in E; subst; lia|].
    apply Nat.eqb_neq in E. split; [lia|]. intros L. specialize (B' ltac:(lia)). lia.
  - destruct (replace_in p now true _ (displayed s)) as [d|] eqn:Ed.
    + apply (ids_ok_less s); [reflexivity| |exact H]. intros i. unfold all.
      cbn [waiting displayed history]. rewrite !cnt_app, (replace_ids _ _ _ _ _ _ i Ed). lia.
    + destruct (replace_in p now false _ (waiting s)) as [w|] eqn:Ew.
      * apply (ids_ok_less s); [reflexivity| |exact H]. intros i. unfold all.
        cbn [waiting displayed history]. rewrite !cnt_app, (replace_ids _ _ _ _ _ _ i Ew). lia.
      * rewrite B. apply replace_none in Ed, Ew. cbn [id fresh] in Ed, Ew.
        intros i. unfold all in *; cbn [waiting displayed history next].
        rewrite !cnt_app, cnt_insert, cnt_cons.
        change (idf i (fresh r u o t now k)) with (r =? i).
        pose proof (cnt_filter (idf i) (fun x => negb (id x =? r)) (history s)) as F.
        destruct (H i) as [A B']. unfold all in A, B'. rewrite !cnt_app in A, B'.
        destruct (r =? i) eqn:E.
        -- apply Nat.eqb_eq in E; subst. rewrite Ed, Ew, filter_ids. lia.
        -- apply Nat.eqb_neq in E. split; [lia|]. intros L. specialize (B' ltac:(lia)). lia.
Qed.

Lemma lock_cnt i b f l : (forall n, f (set_locked b n) = true -> f n = true) ->
  cnt f (lock_id i b l) <= cnt f l.
Proof.
  intros K. apply cnt_map. intros n. destruct (id n =? i); auto.
Qed.

Lemma update_ids p c now s : ids_ok s -> ids_ok (update p c now s).
Proof.
  apply ids_ok_less; [apply update_fields|]. intros i. apply update_cnt, mono_idf.
Qed.

Lemma map_all_cnt f g s : (forall n, f (g n) = true -> f n = true) ->
  cnt f (all (map_all g s)) <= cnt f (all s).
Proof.
  intros K. unfold all, map_all. cbn [waiting displayed history]. rewrite !cnt_app.
  pose proof (cnt_map f g (waiting s) K). pose proof (cnt_map f g (displayed s) K).
  pose proof (cnt_map f g (history s) K). lia.
Qed.

Lemma close_fields c i s : next (close c i s) = next s /\ pause (close c i s) = pause s /\
  menu (close c i s) = menu s.
Proof. unfold close. destruct (take i (displayed s)), (take i (waiting s)). repeat split. Qed.

Theorem ids_unique p c s es : bump_unknown p = true -> ids_ok s -> ids_ok (run p c s es).
Proof.
  intros B. revert s. induction es as [|[now e] es IH]; intros s H; [exact H|].
  apply IH. destruct e; simpl; apply update_ids.
  - now apply notify_ids.
  - apply (ids_ok_less s); [apply close_fields| |exact H]. intros i0. apply close_cnt.
  - exact H.
  - apply (ids_ok_less s); [reflexivity| |exact H]. intros i. reflexivity.
  - apply (ids_ok_less s); [unfold pop; destruct (rev _); reflexivity| |exact H].
    intros i. apply pop_cnt. intros n. auto.
  - apply (ids_ok_less s); [unfold open_menu; destruct (menu s), (lock_first p); reflexivity| |exact H].
    intros j. unfold open_menu, all. destruct (menu s); [destruct (lock_first p)|];
    cbn [waiting displayed history]; rewrite ?cnt_app;
    pose proof (lock_cnt i true (idf j) (displayed s) ltac:(auto)); lia.
  - apply (ids_ok_less s); [unfold menu_done; destruct (menu s); reflexivity| |exact H].
    intros i. unfold menu_done, all. destruct (menu s) as [j|]; [|lia].
    cbn [waiting displayed history]; rewrite !cnt_app.
    pose proof (lock_cnt j false (idf i) (waiting s) ltac:(auto)).
    pose proof (lock_cnt j false (idf i) (displayed s) ltac:(auto)).
    pose proof (lock_cnt j false (idf i) (history s) ltac:(auto)). lia.
  - destruct (reload_pause p).
    + apply (ids_ok_less (map_all (reapply p) (update p c now (with_pause max_pause s))));
        [reflexivity|intros i; reflexivity|].
      apply (ids_ok_less (update p c now (with_pause max_pause s))); [reflexivity| |].
      * intros i. apply map_all_cnt. auto.
      * apply update_ids. apply (ids_ok_less s); [reflexivity|intros i; reflexivity|exact H].
    + apply (ids_ok_less s); [reflexivity| |exact H]. intros i. apply map_all_cnt. auto.
Qed.

(* ---------------------------------------------------------------------- *)
(* The events other than Notify do not add a notification with property f. *)

Definition sticky (n : notif) : notif :=
  Notif (id n) (urg n) (ovr n) (start n) 0 (base n) (scripts n) (runs n) (ran n) (locked n).

Lemma all_pause l s : all (with_pause l s) = all s.
Proof. reflexivity. Qed.

Lemma menu_cnt p i f s : (forall b, keeps f (set_locked b)) ->
  cnt f (all (open_menu p i s)) <= cnt f (all s).
Proof.
  intros K. unfold open_menu, all.
  destruct (menu s); [destruct (lock_first p)|]; cbn [waiting displayed history];
  rewrite ?cnt_app; pose proof (lock_cnt i true f (displayed s) (K true)); lia.
Qed.

Lemma done_cnt f s : (forall b, keeps f (set_locked b)) ->
  cnt f (all (menu_done s)) <= cnt f (all s).
Proof.
  intros K. unfold menu_done, all. destruct (menu s) as [j|]; [|lia].
  cbn [waiting displayed history]; rewrite !cnt_app.
  pose proof (lock_cnt j false f (waiting s) (K false)).
  pose proof (lock_cnt j false f (displayed s) (K false)).
  pose proof (lock_cnt j false f (history s) (K false)). lia.
Qed.

Lemma reload_cnt p c now f s : mono p f -> keeps f (reapply p) ->
  cnt f (all (reload p c now s)) <= cnt f (all s).
Proof.
  intros M K. unfold reload. eapply Nat.le_trans; [apply update_cnt, M|].
  destruct (reload_pause p); rewrite ?all_pause;
  (eapply Nat.le_trans; [apply map_all_cnt, K|]); [|lia].
  rewrite <- (all_pause max_pause s). apply update_cnt, M.
Qed.

Lemma step_cnt p c s now e f : mono p f -> (forall b, keeps f (set_locked b)) ->
  keeps f sticky -> keeps f (reapply p) ->
  (forall r u o t k, e <> Notify r u o t k) ->
  cnt f (all (step p c s (now, e))) <= cnt f (all s).
Proof.
  intros M L S R N. destruct e.
  - exfalso. eapply N. reflexivity.
  - simpl. eapply Nat.le_trans; [apply update_cnt, M|]. apply close_cnt.
  - apply update_cnt, M.
  - simpl. eapply Nat.le_trans; [apply update_cnt, M|]. rewrite all_pause. lia.
  - simpl. eapply Nat.le_trans; [apply update_cnt, M|]. apply pop_cnt, S.
  - simpl. eapply Nat.le_trans; [apply update_cnt, M|]. apply menu_cnt, L.
  - simpl. eapply Nat.le_trans; [apply update_cnt, M|]. apply done_cnt, L.
  - exact (reload_cnt p c now f s M R).
Qed.

Lemma notify_cnt p now r u o t k f s :
  f (fresh (if r =? 0 then S (next s) else r) u o t now k) = false ->
  f (run_script p now (fresh r u o t now k)) = false ->
  cnt f (all (notify p now r u o t k s)) <= cnt f (all s).
Proof.
  intros F G. unfold notify, all. destruct (r =? 0).
  - cbn [waiting displayed history]. rewrite !cnt_app, cnt_insert, cnt_cons, F. lia.
  - destruct (replace_in p now true _ (displayed s)) as [d|] eqn:Ed.
    + destruct (replace_some _ _ _ _ f _ _ Ed) as [x [_ C]]. cbn [waiting displayed history].
      rewrite !cnt_app. rewrite (cnt_cons f (run_script _ _ _)), G in C. norm. lia.
    + destruct (replace_in p now false _ (waiting s)) as [w|] eqn:Ew.
      * destruct (replace_some _ _ _ _ f _ _ Ew) as [x [_ C]]. cbn [waiting displayed history].
        rewrite !cnt_app. rewrite (cnt_cons f (fresh _ _ _ _ _ _)), F in C. norm. lia.
      * pose proof (cnt_filter f (fun x => negb (id x =? r)) (history s)).
        destruct (bump_unknown p); cbn [waiting displayed history];
        rewrite !cnt_app, cnt_insert, cnt_cons, F; lia.
Qed.

(* ---------------------------------------------------------------------- *)
(* Scripts run once per notification (D-3, D-4). *)

Definition once (n : notif) : bool :=
  (scripts n =? base n) && (runs n <=? scripts n) && (ran n || (runs n <? 1)).

Definition twice (n : notif) : bool := negb (once n).

Ltac bools := repeat (rewrite ?andb_true_iff, ?orb_true_iff, ?Nat.eqb_eq, ?Nat.leb_le, ?Nat.ltb_lt in *).

Lemma once_run p now n : rerun p = false -> once n = true -> once (run_script p now n) = true.
Proof.
  intros R O. unfold once, run_script in *. rewrite R. cbn [scripts base runs ran].
  destruct (ran n); simpl in *; bools; [tauto|]. intuition lia.
Qed.

Lemma twice_mono p : rerun p = false -> mono p twice.
Proof.
  intros R now n. unfold twice. destruct (once n) eqn:O; [|auto].
  now rewrite (once_run p now n R O).
Qed.

Lemma once_reapply p n : reapply_adds p = false -> once n = true -> once (reapply p n) = true.
Proof.
  intros A O. unfold once, reapply in *. rewrite A. cbn [scripts base runs ran].
  bools. intuition lia.
Qed.

Lemma once_fresh i u o t now k : once (fresh i u o t now k) = true.
Proof. unfold once, fresh. cbn. now rewrite Nat.eqb_refl. Qed.

Theorem scripts_once p c s es : rerun p = false -> reapply_adds p = false ->
  cnt twice (all s) = 0 -> cnt twice (all (run p c s es)) = 0.
Proof.
  intros R A. revert s. induction es as [|[now e] es IH]; intros s H; [exact H|].
  apply IH. enough (cnt twice (all (step p c s (now, e))) <= cnt twice (all s)) by lia.
  destruct e as [r u o t k| | | | | | |];
    try (apply step_cnt; [apply twice_mono, R|intros b n; auto|intros n; auto|
      intros n; unfold twice; destruct (once n) eqn:O; [now rewrite once_reapply|auto]|
      discriminate]).
  simpl. eapply Nat.le_trans; [apply update_cnt, twice_mono, R|].
  apply notify_cnt; unfold twice; [now rewrite once_fresh|].
  now rewrite once_run by (auto using once_fresh).
Qed.

(* ---------------------------------------------------------------------- *)
(* Only the notification of the running menu is locked (D-6). *)

Definition held (m : option nat) (n : notif) : bool :=
  match m with Some i => id n =? i | None => false end.

Definition loose (m : option nat) (n : notif) : bool := locked n && negb (held m n).

Lemma notify_menu p now r u o t k s : menu (notify p now r u o t k s) = menu s.
Proof.
  unfold notify. destruct (_ =? 0); [reflexivity|].
  destruct (replace_in _ _ _ _ (displayed s)); [reflexivity|].
  destruct (replace_in _ _ _ _ (waiting s)); [reflexivity|]. now destruct (bump_unknown p).
Qed.

Lemma reload_menu p c now s : menu (reload p c now s) = menu s.
Proof.
  unfold reload. rewrite (proj2 (proj2 (update_fields _ _ _ _))).
  destruct (reload_pause p); simpl; [|reflexivity].
  now rewrite (proj2 (proj2 (update_fields _ _ _ _))).
Qed.

Lemma loose_some_none i n : loose (Some i) n = true -> loose None n = true.
Proof. unfold loose. destruct (locked n); simpl; auto. Qed.

Lemma loose_lock i n :
  loose (Some i) (if id n =? i then set_locked true n else n) = true -> loose None n = true.
Proof.
  destruct (id n =? i) eqn:E; [|apply loose_some_none].
  unfold loose, set_locked. simpl. rewrite E. discriminate.
Qed.

Lemma loose_unlock j n :
  loose None (if id n =? j then set_locked false n else n) = true -> loose (Some j) n = true.
Proof.
  destruct (id n =? j) eqn:E; unfold loose, set_locked; simpl; [discriminate|].
  rewrite E. now destruct (locked n).
Qed.

Lemma loose_mono p m : mono p (loose m).
Proof. intros t n. destruct m; simpl; auto. Qed.

Theorem one_lock p c s es : lock_first p = false ->
  cnt (loose (menu s)) (all s) = 0 -> cnt (loose (menu (run p c s es))) (all (run p c s es)) = 0.
Proof.
  intros F. revert s. induction es as [|[now e] es IH]; intros s H; [exact H|].
  apply IH. cbn [step].
  assert (U : forall s', cnt (loose (menu s')) (all (update p c now s')) <= cnt (loose (menu s')) (all s')
                         /\ menu (update p c now s') = menu s')
    by (intros s'; split; [apply update_cnt, loose_mono|apply update_fields]).
  destruct e as [r u o t k|i| | | |i| |].
  - destruct (U (notify p now r u o t k s)) as [A B]. rewrite B, notify_menu in *.
    enough (cnt (loose (menu s)) (all (notify p now r u o t k s)) <= cnt (loose (menu s)) (all s)) by lia.
    apply notify_cnt; destruct (menu s); reflexivity.
  - destruct (U (close c i s)) as [A B]. rewrite B, (proj2 (proj2 (close_fields c i s))) in *.
    pose proof (close_cnt c i (loose (menu s)) s). lia.
  - destruct (U s) as [A B]. rewrite B. lia.
  - destruct (U (with_pause l s)) as [A B]. rewrite B in *. cbn [menu with_pause] in *.
    rewrite all_pause in A. lia.
  - destruct (U (pop s)) as [A B]. rewrite B in *.
    assert (Hm : menu (pop s) = menu s) by (unfold pop; now destruct (rev _)). rewrite Hm in *.
    pose proof (pop_cnt (loose (menu s)) s ltac:(intros n; destruct (menu s); simpl; auto)). lia.
  - destruct (menu s) as [j|] eqn:M.
    + assert (E : open_menu p i s = s) by (unfold open_menu; now rewrite M, F).
      rewrite E. destruct (U s) as [A B]. rewrite B, M in *. lia.
    + set (s1 := State (waiting s) (lock_id i true (displayed s)) (history s) (next s) (pause s) (Some i)).
      assert (E : open_menu p i s = s1) by (unfold open_menu; now rewrite M).
      rewrite E. destruct (U s1) as [A B]. rewrite B in *. cbn [menu s1] in *.
      enough (cnt (loose (Some i)) (all s1) <= cnt (loose None) (all s)) by lia.
      unfold all, s1, lock_id. cbn [waiting displayed history]. rewrite !cnt_app.
      pose proof (cnt_le _ _ (waiting s) (loose_some_none i)).
      pose proof (cnt_le _ _ (history s) (loose_some_none i)).
      pose proof (cnt_map2 _ _ _ (displayed s) (loose_lock i)). lia.
  - destruct (menu s) as [j|] eqn:M.
    + set (s1 := State (lock_id j false (waiting s)) (lock_id j false (displayed s))
                       (lock_id j false (history s)) (next s) (pause s) None).
      assert (E : menu_done s = s1) by (unfold menu_done; now rewrite M).
      rewrite E. destruct (U s1) as [A B]. rewrite B in *. cbn [menu s1] in *.
      enough (cnt (loose None) (all s1) <= cnt (loose (Some j)) (all s)) by lia.
      unfold all, s1, lock_id. cbn [waiting displayed history]. rewrite !cnt_app.
      pose proof (loose_unlock j) as G.
      pose proof (cnt_map2 _ _ _ (waiting s) G). pose proof (cnt_map2 _ _ _ (displayed s) G).
      pose proof (cnt_map2 _ _ _ (history s) G). lia.
    + assert (E : menu_done s = s) by (unfold menu_done; now rewrite M).
      rewrite E. destruct (U s) as [A B]. rewrite B, M in *. lia.
  - rewrite reload_menu.
    pose proof (reload_cnt p c now (loose (menu s)) s (loose_mono p _)
      ltac:(intros n; destruct (menu s); simpl; auto)). lia.
Qed.

(* ---------------------------------------------------------------------- *)
(* The bounds of one update: the limit and the pause level. *)

Lemma length_insert n l : length (insert n l) = S (length l).
Proof.
  induction l as [|x r IH]; [reflexivity|]. cbn [insert].
  destruct (before x n); cbn [length]; lia.
Qed.

Lemma scan_len c pz now : forall d w h d' w' h',
  scan c pz now d w h = (d', w', h') -> length d' <= length d.
Proof.
  induction d as [|n r IH]; intros w h d' w' h' E; simpl in E; [inversion E; subst; simpl; lia|].
  destruct (locked n); [|destruct (finished now n); [|destruct (ready pz n)]];
  try (destruct (scan c pz now r w h) as [[d1 w1] h1] eqn:E1; inversion E; subst;
       specialize (IH _ _ _ _ _ E1); simpl; lia);
  specialize (IH _ _ _ _ _ E); simpl; lia.
Qed.

Lemma fill_len p c pz now : forall w d w' d',
  length d <= limit c -> fill p c pz now w d = (w', d') -> length d' <= limit c.
Proof.
  induction w as [|n r IH]; intros d w' d' L E; simpl in E; [now inversion E; subst|].
  destruct (length d <? limit c) eqn:LT; [|now inversion E; subst].
  apply Nat.ltb_lt in LT. destruct (ready pz n).
  - eapply IH; [|exact E]. rewrite length_insert. lia.
  - destruct (fill p c pz now r d) as [w1 d1] eqn:E1. inversion E; subst. exact (IH _ _ _ L E1).
Qed.

Lemma seep_len p pz now : forall fuel w d w' d',
  seep p pz now fuel w d = (w', d') -> length d' = length d.
Proof.
  induction fuel as [|fuel IH]; intros w d w' d' E; simpl in E; [now inversion E|].
  destruct (pick (seep_dir p) pz w) as [[x r]|]; [|now inversion E].
  destruct d as [|y d0] eqn:D; [now inversion E|]. rewrite <- D in *.
  destruct (before x (last d x)); [|now inversion E].
  rewrite (IH _ _ _ _ E), length_insert.
  assert (L := app_removelast_last x (ltac:(subst; discriminate) : d <> [])).
  apply (f_equal (@length notif)) in L. rewrite length_app in L. simpl in L. lia.
Qed.

Theorem update_limit p c now s : length (displayed s) <= limit c ->
  length (displayed (update p c now s)) <= limit c.
Proof.
  intros L. unfold update.
  destruct (scan c (pause s) now (displayed s) (waiting s) (history s)) as [[d1 w1] h1] eqn:E1.
  destruct (fill p c (pause s) now w1 d1) as [w2 d2] eqn:E2.
  apply scan_len in E1. apply fill_len in E2; [|lia].
  destruct (length d2 =? limit c); [|exact E2].
  destruct (seep p (pause s) now _ w2 d2) as [w3 d3] eqn:E3. apply seep_len in E3. simpl. lia.
Qed.

(* A displayed notification that is not locked has a level at least the pause level. *)
Definition hidden (pz : nat) (n : notif) : bool := negb (locked n) && negb (ready pz n).

Lemma scan_shown c pz now : forall d w h d' w' h',
  scan c pz now d w h = (d', w', h') -> cnt (hidden pz) d' = 0.
Proof.
  induction d as [|n r IH]; intros w h d' w' h' E; simpl in E; [now inversion E|].
  destruct (locked n) eqn:Lk; [|destruct (finished now n); [|destruct (ready pz n) eqn:R]];
  try (destruct (scan c pz now r w h) as [[d1 w1] h1] eqn:E1; inversion E; subst;
       rewrite cnt_cons, (IH _ _ _ _ _ E1); unfold hidden; rewrite ?Lk, ?R; reflexivity);
  exact (IH _ _ _ _ _ E).
Qed.

Lemma fill_shown p c pz now : forall w d w' d',
  cnt (hidden pz) d = 0 -> fill p c pz now w d = (w', d') -> cnt (hidden pz) d' = 0.
Proof.
  induction w as [|n r IH]; intros d w' d' H E; simpl in E; [now inversion E; subst|].
  destruct (length d <? limit c); [|now inversion E; subst].
  destruct (ready pz n) eqn:R.
  - eapply IH; [|exact E]. rewrite cnt_insert, cnt_cons, H. unfold hidden, ready in *.
    cbn [run_script ovr locked]. now rewrite R, andb_false_r.
  - destruct (fill p c pz now r d) as [w1 d1] eqn:E1. inversion E; subst. exact (IH _ _ _ H E1).
Qed.

Lemma split_ready_ready pz : forall l x r, split_ready pz l = Some (x, r) -> ready pz x = true.
Proof.
  induction l as [|y l IH]; intros x r E; simpl in E; [discriminate|].
  destruct (ready pz y) eqn:R; [now inversion E; subst|].
  destruct (split_ready pz l) as [[z r']|]; [|discriminate]. inversion E; subst. now apply (IH _ r').
Qed.

Lemma pick_ready dr pz l x r : pick dr pz l = Some (x, r) -> ready pz x = true.
Proof.
  destruct dr; simpl; [|apply split_ready_ready].
  destruct l as [|y l]; [discriminate|]. destruct (ready pz y) eqn:R; [|discriminate].
  intros E. now inversion E; subst.
Qed.

Lemma seep_shown p pz now : forall fuel w d w' d',
  cnt (hidden pz) d = 0 -> seep p pz now fuel w d = (w', d') -> cnt (hidden pz) d' = 0.
Proof.
  induction fuel as [|fuel IH]; intros w d w' d' H E; simpl in E; [now inversion E; subst|].
  destruct (pick (seep_dir p) pz w) as [[x r]|] eqn:P; [|now inversion E; subst].
  destruct d as [|y d0] eqn:D; [now inversion E; subst|]. rewrite <- D in *.
  destruct (before x (last d x)); [|now inversion E; subst].
  eapply IH; [|exact E]. rewrite cnt_insert, cnt_cons.
  assert (Rx : hidden pz (run_script p now x) = false)
    by (pose proof (pick_ready _ _ _ _ _ P) as R; unfold hidden, ready in *;
        cbn [run_script ovr locked]; now rewrite R, andb_false_r).
  rewrite Rx. rewrite (last_cnt (hidden pz) d x) in H by (subst; discriminate). lia.
Qed.

Theorem update_pause p c now s n : In n (displayed (update p c now s)) ->
  locked n = false -> pause s <= ovr n.
Proof.
  intros I Lk. unfold update in I.
  destruct (scan c (pause s) now (displayed s) (waiting s) (history s)) as [[d1 w1] h1] eqn:E1.
  destruct (fill p c (pause s) now w1 d1) as [w2 d2] eqn:E2.
  apply scan_shown in E1. apply (fill_shown _ _ _ _ _ _ _ _ E1) in E2.
  assert (Z : cnt (hidden (pause s)) (displayed (let '(w3, d3) :=
      if length d2 =? limit c then seep p (pause s) now (length w2 + length d2) w2 d2
      else (w2, d2) in State w3 d3 h1 (next s) (pause s) (menu s))) = 0).
  { destruct (length d2 =? limit c); [|exact E2].
    destruct (seep p (pause s) now _ w2 d2) as [w3 d3] eqn:E3.
    exact (seep_shown _ _ _ _ _ _ _ _ E2 E3). }
  pose proof (cnt_zero _ _ _ Z I) as Hn. unfold hidden, ready in Hn. rewrite Lk in Hn.
  simpl in Hn. apply negb_false_iff, Nat.leb_le in Hn. exact Hn.
Qed.

(* The walk forward finds a ready notification when there is one (D-2). *)
Theorem next_walk_finds pz w : pick Next pz w = None -> forall n, In n w -> ready pz n = false.
Proof.
  simpl. induction w as [|x r IH]; intros E n I; [destruct I|]. simpl in E.
  destruct (ready pz x) eqn:R; [discriminate|].
  destruct (split_ready pz r) as [[y r']|]; [discriminate|].
  destruct I as [<-|I]; [exact R|exact (IH eq_refl n I)].
Qed.

(* ---------------------------------------------------------------------- *)
(* The history stays within history_length. *)

Definition hist_ok (c : config) (s : state) : Prop := length (history s) <= hist_len c.

Lemma push_len c h n : 0 < hist_len c -> length h <= hist_len c -> length (push c h n) <= hist_len c.
Proof.
  intros P L. unfold push. destruct (hist_len c <=? length h) eqn:E;
  rewrite (proj2 (Nat.ltb_lt _ _) P); simpl; rewrite length_app; simpl.
  - destruct h; simpl in *; lia.
  - apply Nat.leb_gt in E. lia.
Qed.

Lemma scan_hist c pz now : 0 < hist_len c -> forall d w h d' w' h',
  length h <= hist_len c -> scan c pz now d w h = (d', w', h') -> length h' <= hist_len c.
Proof.
  intros P. induction d as [|n r IH]; intros w h d' w' h' L E; simpl in E;
  [now inversion E; subst|].
  destruct (locked n); [|destruct (finished now n); [|destruct (ready pz n)]];
  try (destruct (scan c pz now r w h) as [[d1 w1] h1] eqn:E1; inversion E; subst;
       exact (IH _ _ _ _ _ L E1));
  [exact (IH _ _ _ _ _ (push_len c h n P L) E)|exact (IH _ _ _ _ _ L E)].
Qed.

Lemma update_hist p c now s : 0 < hist_len c -> hist_ok c s -> hist_ok c (update p c now s).
Proof.
  intros P L. unfold hist_ok, update.
  destruct (scan c (pause s) now (displayed s) (waiting s) (history s)) as [[d1 w1] h1] eqn:E1.
  apply (scan_hist _ _ _ P _ _ _ _ _ _ L) in E1.
  destruct (fill p c (pause s) now w1 d1) as [w2 d2].
  destruct (length d2 =? limit c); [destruct (seep _ _ _ _ w2 d2)|]; exact E1.
Qed.

Lemma length_filter {A} (g : A -> bool) l : length (filter g l) <= length l.
Proof. induction l as [|x r IH]; simpl; [lia|]. destruct (g x); simpl; lia. Qed.

Theorem history_bounded p c s es : 0 < hist_len c -> hist_ok c s -> hist_ok c (run p c s es).
Proof.
  intros P. revert s. induction es as [|[now e] es IH]; intros s H; [exact H|].
  apply IH. unfold hist_ok in *.
  destruct e as [r u o t k|i| | | |i| |]; cbn [step];
    try (apply update_hist; [exact P|unfold hist_ok]).
  - unfold notify. destruct (r =? 0); [exact H|].
    destruct (replace_in _ _ _ _ (displayed s)); [exact H|].
    destruct (replace_in _ _ _ _ (waiting s)); [exact H|].
    destruct (bump_unknown p); simpl; [|exact H].
    pose proof (length_filter (fun x => negb (id x =? r)) (history s)). lia.
  - unfold close. destruct (take i (displayed s)) as [od d], (take i (waiting s)) as [ow w].
    destruct ow; [|destruct od]; simpl; try apply push_len; assumption.
  - exact H.
  - exact H.
  - unfold pop. destruct (rev (history s)) as [|n r] eqn:E; [exact H|]. simpl.
    rewrite length_rev. apply (f_equal (@length notif)) in E. rewrite length_rev in E.
    simpl in E. lia.
  - unfold open_menu. destruct (menu s); [destruct (lock_first p)|]; exact H.
  - unfold menu_done. destruct (menu s); [simpl; unfold lock_id; rewrite length_map|]; exact H.
  - destruct (reload_pause p); simpl; rewrite length_map; [|exact H].
    apply update_hist; [exact P|exact H].
Qed.

(* ---------------------------------------------------------------------- *)
(* A reload keeps the pause level (D-3); the action position (D-7). *)

Theorem reload_keeps_pause p c now s : reload_pause p = false ->
  pause (reload p c now s) = pause s.
Proof.
  intros R. unfold reload. rewrite R. now rewrite (proj1 (proj2 (update_fields _ _ _ _))).
Qed.

Theorem action_in_range p s pos : action_len p = Displayed -> action_le p = true ->
  action_refused p s pos = false <-> pos < length (displayed s).
Proof.
  intros L E. unfold action_refused. rewrite L, E. apply Nat.leb_gt.
Qed.
