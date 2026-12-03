(* The queues of dunst 1.13.2 (src/queues.c): waiting, displayed, history.
   Fullscreen, stack tags, duplicates, marks of a click and indicate_hidden
   are not in the model (proof.json, "uncovered"). Time is in arbitrary
   units; a timeout of 0 is "never". *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

Inductive queue := Waiting | Displayed.
Inductive dir := Prev | Next.

(* The decisions of the code that the claims read. Shipped.v gives the
   values of dunst; the repairs change one field each. *)
Record policy := Policy {
  action_len : queue;    (* NotificationAction compares the position with this list *)
  action_le : bool;      (* it refuses "len <= pos" (true) or "len < pos" (false) *)
  seep_dir : dir;        (* queues_update, step 5: the walk from the waiting head *)
  rerun : bool;          (* always_run_script: the scripts run at each display *)
  reload_pause : bool;   (* reload sets the pause level to 100, then to 0 *)
  reapply_adds : bool;   (* the reapply of a reload adds the scripts again *)
  bump_unknown : bool;   (* an unknown replaces_id moves the counter, drops history *)
  lock_first : bool;     (* the menu locks before it checks for a running menu *)
}.

(* The settings of the user. *)
Record config := Config { limit : nat; hist_len : nat }.

Record notif := Notif {
  id : nat; urg : nat; ovr : nat; start : nat; timeout : nat;
  base : nat;            (* the scripts that the rules give *)
  scripts : nat;         (* the length of n->scripts *)
  runs : nat;            (* how many scripts ran *)
  ran : bool;            (* n->script_run *)
  locked : bool }.

Record state := State {
  waiting : list notif; displayed : list notif; history : list notif;
  next : nat; pause : nat; menu : option nat }.

Definition all (s : state) := waiting s ++ displayed s ++ history s.

Definition run_script (p : policy) (now : nat) (n : notif) : notif :=
  let go := negb (ran n && negb (rerun p)) in
  Notif (id n) (urg n) (ovr n) now (timeout n) (base n) (scripts n)
        (if go then runs n + scripts n else runs n) true (locked n).

Definition set_locked (b : bool) (n : notif) : notif :=
  Notif (id n) (urg n) (ovr n) (start n) (timeout n) (base n) (scripts n)
        (runs n) (ran n) b.

(* notification_cmp with sort = true: critical first, then the older ID. *)
Definition before (a b : notif) : bool :=
  (urg b <? urg a) || ((urg a =? urg b) && (id a <? id b)).

(* g_queue_insert_sorted *)
Fixpoint insert (n : notif) (l : list notif) : list notif :=
  match l with
  | [] => [n]
  | x :: r => if before x n then x :: insert n r else n :: l
  end.

Definition ready (pz : nat) (n : notif) : bool := pz <=? ovr n.

Definition finished (now : nat) (n : notif) : bool :=
  (0 <? timeout n) && (timeout n <? now - start n).

(* queues_history_push *)
Definition push (c : config) (h : list notif) (n : notif) : list notif :=
  if (0 <? hist_len c) && (hist_len c <=? length h) then tl h ++ [n] else h ++ [n].

(* queues_update, step 1: the displayed notifications. *)
Fixpoint scan (c : config) (pz now : nat) (d w h : list notif)
  : list notif * list notif * list notif :=
  match d with
  | [] => ([], w, h)
  | n :: r =>
      if locked n then let '(d', w', h') := scan c pz now r w h in (n :: d', w', h')
      else if finished now n then scan c pz now r w (push c h n)
      else if ready pz n then let '(d', w', h') := scan c pz now r w h in (n :: d', w', h')
      else scan c pz now r (insert n w) h
  end.

(* Step 3: from the waiting head into the display, up to the limit. *)
Fixpoint fill (p : policy) (c : config) (pz now : nat) (w d : list notif)
  : list notif * list notif :=
  match w with
  | [] => ([], d)
  | n :: r =>
      if length d <? limit c then
        if ready pz n then fill p c pz now r (insert (run_script p now n) d)
        else let '(w', d') := fill p c pz now r d in (n :: w', d')
      else (w, d)
  end.

(* The first ready waiting notification and the others. *)
Fixpoint split_ready (pz : nat) (l : list notif) : option (notif * list notif) :=
  match l with
  | [] => None
  | x :: r =>
      if ready pz x then Some (x, r)
      else match split_ready pz r with
           | Some (y, r') => Some (y, x :: r')
           | None => None
           end
  end.

(* Step 5 starts at the waiting head; while it is not ready it moves to
   i_waiting->prev (dunst) or ->next. *)
Definition pick (dr : dir) (pz : nat) (w : list notif) : option (notif * list notif) :=
  match dr, w with
  | Prev, x :: r => if ready pz x then Some (x, r) else None
  | Prev, [] => None
  | Next, _ => split_ready pz w
  end.

(* Step 5: swap a more important ready waiting notification with the last
   displayed one. *)
Fixpoint seep (p : policy) (pz now fuel : nat) (w d : list notif) : list notif * list notif :=
  match fuel with
  | 0 => (w, d)
  | S f =>
      match pick (seep_dir p) pz w, d with
      | Some (x, w'), _ :: _ =>
          let t := last d x in
          if before x t
          then seep p pz now f (insert t w') (insert (run_script p now x) (removelast d))
          else (w, d)
      | _, _ => (w, d)
      end
  end.

Definition update (p : policy) (c : config) (now : nat) (s : state) : state :=
  let '(d1, w1, h1) := scan c (pause s) now (displayed s) (waiting s) (history s) in
  let '(w2, d2) := fill p c (pause s) now w1 d1 in
  let '(w3, d3) := if length d2 =? limit c
                   then seep p (pause s) now (length w2 + length d2) w2 d2
                   else (w2, d2) in
  State w3 d3 h1 (next s) (pause s) (menu s).

(* MAX_PAUSE_LEVEL; the property pauseLevel is clamped to it. *)
Definition max_pause := 100.

Definition with_pause (l : nat) (s : state) : state :=
  State (waiting s) (displayed s) (history s) (next s) (Nat.min l max_pause) (menu s).

(* queues_notification_replace_id: the new one takes the place of the old. *)
Fixpoint replace_in (p : policy) (now : nat) (shown : bool) (n : notif) (l : list notif)
  : option (list notif) :=
  match l with
  | [] => None
  | x :: r =>
      if id x =? id n then Some ((if shown then run_script p now n else n) :: r)
      else match replace_in p now shown n r with
           | Some r' => Some (x :: r')
           | None => None
           end
  end.

Definition fresh (i u o t now k : nat) : notif := Notif i u o now t k k 0 false false.

(* Notify: r is replaces_id, k the scripts of the rules. *)
Definition notify (p : policy) (now r u o t k : nat) (s : state) : state :=
  if r =? 0 then
    State (insert (fresh (S (next s)) u o t now k) (waiting s)) (displayed s) (history s)
          (S (next s)) (pause s) (menu s)
  else
    let n := fresh r u o t now k in
    match replace_in p now true n (displayed s) with
    | Some d => State (waiting s) d (history s) (next s) (pause s) (menu s)
    | None =>
        match replace_in p now false n (waiting s) with
        | Some w => State w (displayed s) (history s) (next s) (pause s) (menu s)
        | None =>
            if bump_unknown p
            then State (insert n (waiting s)) (displayed s)
                       (filter (fun x => negb (id x =? r)) (history s))
                       (Nat.max (next s) r) (pause s) (menu s)
            else State (insert n (waiting s)) (displayed s) (history s)
                       (next s) (pause s) (menu s)
        end
    end.

Fixpoint take (i : nat) (l : list notif) : option notif * list notif :=
  match l with
  | [] => (None, [])
  | x :: r => if id x =? i then (Some x, r) else let '(o, r') := take i r in (o, x :: r')
  end.

(* queues_notification_close_id: the first match in displayed, then in
   waiting; the last match goes to the history. *)
Definition close (c : config) (i : nat) (s : state) : state :=
  let '(od, d) := take i (displayed s) in
  let '(ow, w) := take i (waiting s) in
  let h := match ow, od with
           | Some x, _ | None, Some x => push c (history s) x
           | None, None => history s
           end in
  State w d h (next s) (pause s) (menu s).

(* queues_history_pop with sticky_history: the newest, without timeout. *)
Definition pop (s : state) : state :=
  match rev (history s) with
  | [] => s
  | n :: r =>
      State (insert (Notif (id n) (urg n) (ovr n) (start n) 0 (base n) (scripts n)
                           (runs n) (ran n) (locked n)) (waiting s))
            (displayed s) (rev r) (next s) (pause s) (menu s)
  end.

Definition lock_id (i : nat) (b : bool) (l : list notif) : list notif :=
  map (fun x => if id x =? i then set_locked b x else x) l.

(* notification_open_context_menu, then context_menu_for. *)
Definition open_menu (p : policy) (i : nat) (s : state) : state :=
  match menu s with
  | Some _ =>
      if lock_first p
      then State (waiting s) (lock_id i true (displayed s)) (history s)
                 (next s) (pause s) (menu s)
      else s
  | None =>
      State (waiting s) (lock_id i true (displayed s)) (history s)
            (next s) (pause s) (Some i)
  end.

(* context_menu_result_dispatch unlocks the notifications of its menu. *)
Definition menu_done (s : state) : state :=
  match menu s with
  | None => s
  | Some i => State (lock_id i false (waiting s)) (lock_id i false (displayed s))
                    (lock_id i false (history s)) (next s) (pause s) None
  end.

(* queues_reapply_all_rules: the rule "original", then all rules. *)
Definition reapply (p : policy) (n : notif) : notif :=
  Notif (id n) (urg n) (ovr n) (start n) (timeout n) (base n)
        (if reapply_adds p then scripts n + (if 0 <? base n then 1 else 0) + base n
         else base n)
        (runs n) (ran n) (locked n).

Definition map_all (f : notif -> notif) (s : state) : state :=
  State (map f (waiting s)) (map f (displayed s)) (map f (history s))
        (next s) (pause s) (menu s).

(* dunst.c:reload *)
Definition reload (p : policy) (c : config) (now : nat) (s : state) : state :=
  let s1 := if reload_pause p then update p c now (with_pause max_pause s) else s in
  let s2 := map_all (reapply p) s1 in
  let s3 := if reload_pause p then with_pause 0 s2 else s2 in
  update p c now s3.

(* dbus.c:dbus_cb_dunst_NotificationAction *)
Definition action_refused (p : policy) (s : state) (pos : nat) : bool :=
  let len := match action_len p with
             | Waiting => length (waiting s)
             | Displayed => length (displayed s)
             end in
  if action_le p then len <=? pos else len <? pos.

Inductive event :=
| Notify (r u o t k : nat)
| Close (i : nat)
| Update
| Pause (l : nat)
| Pop
| Menu (i : nat)
| MenuDone
| Reload.

Definition step (p : policy) (c : config) (s : state) (te : nat * event) : state :=
  let '(now, e) := te in
  match e with
  | Notify r u o t k => update p c now (notify p now r u o t k s)
  | Close i => update p c now (close c i s)
  | Update => update p c now s
  | Pause l => update p c now (with_pause l s)
  | Pop => update p c now (pop s)
  | Menu i => update p c now (open_menu p i s)
  | MenuDone => update p c now (menu_done s)
  | Reload => reload p c now s
  end.

Definition run (p : policy) (c : config) (s : state) (es : list (nat * event)) : state :=
  fold_left (step p c) es s.
