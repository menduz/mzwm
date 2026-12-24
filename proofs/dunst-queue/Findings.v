(* The defects D-1 to D-7 of doc/dunst.md: each is a trace of the shipped
   policy (Shipped.v, generated from the source of dunst). The claims of
   Claims.v hold for the repaired policy. *)
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
From DunstQueue Require Import Model Claims Order Shipped Kwm.

(* notification_limit 1, 2 or 3; history_length 0 (no limit). *)
Definition c1 := Config 1 0.
Definition c2 := Config 2 0.
Definition c3 := Config 3 0.

Definition ids (l : list notif) := map id l.

(* One repair for each finding. *)
Definition repaired : policy := {|
  action_len := Displayed; action_le := true; seep_dir := Next; rerun := false;
  reload_pause := false; reapply_adds := false; bump_unknown := true; lock_first := false |}.

Example repaired_meets :
  bump_unknown repaired = true /\ rerun repaired = false /\ reapply_adds repaired = false /\
  lock_first repaired = false /\ reload_pause repaired = false /\
  action_len repaired = Displayed /\ action_le repaired = true /\ seep_dir repaired = Next.
Proof. repeat split. Qed.

Example initial_meets :
  ids_ok initial /\ cnt twice (all initial) = 0 /\
  cnt (loose (menu initial)) (all initial) = 0 /\ hist_ok (Config 1 1) initial.
Proof. repeat split; vm_compute; try lia. Qed.

(* D-1: Notify replaces_id 3 before dunst gave the ID 3. *)
Definition unknown_id := [(0, Notify 3 1 0 0 0); (0, Notify 0 1 0 0 0); (0, Notify 0 1 0 0 0)].

Example unknown_id_collides :
  let s := run shipped c2 initial unknown_id in
  (ids (waiting s), ids (displayed s), ids (history s)) = ([3], [2; 3], []) /\
  let s' := step shipped c2 s (0, Close 3) in
  (ids (waiting s'), ids (displayed s'), ids (history s')) = ([], [2], [3]).
Proof. vm_compute. split; reflexivity. Qed.

(* D-2: limit 1, pause 50. A low notification with level 60 is shown; a
   critical one with level 0 waits at the head; a normal one with level 60,
   ready and more important than the low one, waits behind it. *)
Definition behind_head := [(0, Notify 0 0 60 0 0); (1, Pause 50); (2, Notify 0 2 0 0 0);
                           (3, Notify 0 1 60 0 0)].

Example ready_stays_behind :
  let s := run shipped c1 initial behind_head in
  (map urg (displayed s), map urg (waiting s), map (ready (pause s)) (waiting s))
  = ([0], [2; 1], [false; true]).
Proof. reflexivity. Qed.

(* D-3: a pause at level 60, then dunstctl reload. *)
Definition paused_reload := [(0, Notify 0 1 60 0 1); (1, Pause 60); (2, Reload)].

Example reload_clears_pause :
  let s := run shipped c3 initial paused_reload in
  pause s = 0 /\ map (fun n => (scripts n, runs n)) (displayed s) = [(3, 4)].
Proof. vm_compute. split; reflexivity. Qed.

(* D-4: set-paused true, then false. *)
Definition pause_cycle := [(0, Notify 0 1 0 0 1); (1, Pause 100); (2, Pause 0)].

Example pause_reruns : map runs (displayed (run shipped c3 initial pause_cycle)) = [2].
Proof. reflexivity. Qed.

(* D-5: timestamps 2^31 us apart (35 min 47 s); a negative result puts the
   first one (the older) above. *)
Example update_order_wraps :
  (cmp_update cmp_subtracts 0 (2 ^ 31) < 0 /\ 0 < 2 ^ 31)%Z.
Proof. vm_compute. split; reflexivity. Qed.

(* D-6: a menu for 2, then a menu for 3 while the first runs. *)
Definition second_menu := [(0, Notify 0 1 0 5 0); (0, Notify 0 1 0 5 0); (1, Menu 2); (1, Menu 3);
                           (2, MenuDone); (100, Update)].

Example second_menu_locks :
  let s := run shipped c3 initial second_menu in
  (ids (displayed s), map locked (displayed s), menu s) = ([3], [true], None).
Proof. reflexivity. Qed.

(* D-7: two notifications shown, none waiting: dunstctl action 1. *)
Definition two_shown := [(0, Notify 0 1 0 0 0); (0, Notify 0 1 0 0 0)].

Example action_refused_in_range :
  let s := run shipped c3 initial two_shown in
  length (displayed s) = 2 /\ action_refused shipped s 1 = true.
Proof. vm_compute. split; reflexivity. Qed.

(* The repaired policy fixes each trace above. *)
Example repaired_traces :
  (let s := run repaired c2 initial unknown_id in
   (ids (waiting s), ids (displayed s)) = ([5], [3; 4])) /\
  map urg (displayed (run repaired c1 initial behind_head)) = [1] /\
  (let s := run repaired c3 initial paused_reload in
   pause s = 60 /\ map (fun n => (scripts n, runs n)) (displayed s) = [(1, 1)]) /\
  map runs (displayed (run repaired c3 initial pause_cycle)) = [1] /\
  displayed (run repaired c3 initial second_menu) = [] /\
  (let s := run repaired c3 initial two_shown in
   action_refused repaired s 1 = false /\ action_refused repaired s 2 = true).
Proof. vm_compute. repeat split. Qed.

(* The edges of the decisions: the order is strict (urgency, then the older
   ID); a notification expires only after its timeout; 0 is never; the pause
   level is at most 100; a reload adds no script to a notification without
   one; with nothing waiting, only "action 0" works. *)
Example edges :
  let low2 := fresh 2 0 0 0 0 0 in let norm3 := fresh 3 1 0 0 0 0 in
  let low3 := fresh 3 0 0 0 0 0 in
  before norm3 low2 = true /\ before low2 norm3 = false /\ before low2 low3 = true /\
  before low2 low2 = false /\
  map id (displayed (run shipped c3 initial [(0, Notify 0 1 0 5 0); (5, Update)])) = [2] /\
  displayed (run shipped c3 initial [(0, Notify 0 1 0 5 0); (6, Update)]) = [] /\
  displayed (run shipped c3 initial [(0, Notify 0 1 0 1 0); (2, Update)]) = [] /\
  map id (displayed (run shipped c3 initial [(0, Notify 0 1 0 0 0); (99, Update)])) = [2] /\
  pause (run shipped c3 initial [(0, Pause 150)]) = 100 /\
  map scripts (displayed (run shipped c3 initial [(0, Notify 0 1 0 0 0); (1, Reload)])) = [0] /\
  action_refused shipped (run shipped c3 initial two_shown) 0 = false.
Proof. vm_compute. repeat split. Qed.

(* The traces of the findings break the invariants of the claims: two
   notifications with the ID 3 (F01), a notification whose scripts ran twice
   (F04) or that has more scripts than its rules give (F03), a lock outside
   the running menu (F06). *)
Example shipped_breaks_invariants :
  ~ ids_ok (run shipped c2 initial unknown_id) /\
  cnt twice (all (run shipped c3 initial pause_cycle)) = 1 /\
  cnt twice (all (run shipped c3 initial paused_reload)) = 1 /\
  twice (Notif 2 1 0 0 0 1 0 0 false false) = true /\
  twice (Notif 2 1 0 0 0 1 1 1 false false) = true /\
  (let s := run shipped c3 initial second_menu in cnt (loose (menu s)) (all s) = 1).
Proof.
  split; [intros H; specialize (H 3) as [H _]; vm_compute in H; lia|].
  vm_compute. repeat split.
Qed.

(* kwm (src/lib/notify/queue.zig and src/wm/notify/, read by bind_kwm.py) has the repaired policy. *)
Example kwm_is_repaired : kwm = repaired.
Proof. reflexivity. Qed.
