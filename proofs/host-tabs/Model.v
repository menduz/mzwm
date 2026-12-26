(* The tabs of the host windows of kwm: the rules of src/lib/tabs.zig and
   their application to the windows in src/wm/host.zig. A window is a nat; a
   tag mask is a nat, one value: the tags of a window, and a host window
   shows when its tags are the current ones. The outputs, the geometry, the
   order of the focus stack and the drawing are not in the model (proof.json,
   "uncovered"). The names follow the code. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

(* tabs.Candidate and tabs.hosted: is a window in a host window: a window
   of a verified sandbox, or a window of the host (on_host: its cgroup is
   in no sandbox slice and it has no security context), HW1. Tiled or
   floating: the floating state is not in the model (proof.json,
   "uncovered"). *)
Record candidate := Candidate { ssd : bool; sandbox : bool; on_host : bool; warning : bool }.
Definition hosted (c : candidate) : bool := ssd c && (sandbox c || on_host c) && negb (warning c).

(* tabs.can_merge: the keys are the names of the sandboxes, and the key
   "host" of the windows of the host (tabs.host_key), which no sandbox has. *)
Definition can_merge (from to : nat) : bool := from =? to.

(* tabs.active_after_removal: the active tab after the removal of the tab
   index from len tabs. None: no tab is left. *)
Definition active_after_removal (active index len : nat) : option nat :=
  if len =? 1 then None
  else if active <? index then Some active
  else if active =? index then Some (Nat.min index (len - 2))
  else Some (active - 1).

(* tabs.moved_index: the index of the tab from after a drop at the gap to.
   None: the gap before or after the tab, the tab stays. *)
Definition moved_index (from to len : nat) : option nat :=
  if (to =? from) || (to =? from + 1) then None
  else if from <? to then Some (to - 1) else Some to.

(* tabs.Tabs: the windows in the order of the tabs, and the active tab. *)
Record tabs := Tabs { items : list nat; active : nat }.

Definition insert_at (l : list nat) (i : nat) (x : nat) : list nat :=
  firstn i l ++ x :: skipn i l.
Definition remove_at (l : list nat) (i : nat) : list nat :=
  firstn i l ++ skipn (S i) l.

(* Tabs.insert: at most at the end; the new tab is the active one. *)
Definition insert (t : tabs) (x i : nat) : tabs :=
  let j := Nat.min i (length (items t)) in Tabs (insert_at (items t) j x) j.

(* Tabs.remove *)
Definition remove (t : tabs) (i : nat) : tabs :=
  Tabs (remove_at (items t) i)
       (match active_after_removal (active t) i (length (items t)) with
        | Some a => a | None => 0 end).

(* Tabs.move: the tab from goes to the gap to, and it is the active tab. *)
Definition move (t : tabs) (from to : nat) : tabs :=
  match moved_index from to (length (items t)) with
  | None => Tabs (items t) from
  | Some i => Tabs (insert_at (remove_at (items t) from) i (nth from (items t) 0)) i
  end.

(* Tabs.step with a count of k tabs forward, around the end. The Zig takes a
   signed count: a step back by k is a step forward by len - k. *)
Definition step_forward (t : tabs) (k : nat) : nat :=
  (active t + k) mod length (items t).

(* host.zig: a host window has an identity, the key of its sandbox, its tags
   and its tabs. The world is the list of the host windows, in the order of
   the focus stack: the first one had the focus last. *)
Record host := Host { hid : nat; key : nat; htag : nat; tb : tabs }.
Definition world := list host.

(* The decisions of the code that Shipped.v gives: host.find_for, that the
   finding F01 is about (a new window joins only a host window with its own
   tags), and Window.set_tag, that HW23 is about (a change of the tags of a
   tab moves its host window with all its tabs; before HW23 the tab left and
   joined on the new tags). *)
Record policy := Policy { join_same_tags : bool; retag_moves_host : bool }.

Fixpoint index_of (w : nat) (l : list nat) : option nat :=
  match l with
  | [] => None
  | x :: r => if x =? w then Some 0 else option_map S (index_of w r)
  end.

Definition has (w : nat) (h : host) : bool := existsb (Nat.eqb w) (items (tb h)).

(* host.remove: the window leaves its host window; an empty host window goes. *)
Definition leave_host (w : nat) (h : host) : list host :=
  match index_of w (items (tb h)) with
  | None => [h]
  | Some i =>
      let t := remove (tb h) i in
      if length (items t) =? 0 then [] else [Host (hid h) (key h) (htag h) t]
  end.
Definition leave (w : nat) (ws : world) : world := flat_map (leave_host w) ws.

(* host.add: the window leaves its host window of before, then it becomes a
   tab of the host window id at the gap i (None: after the active tab), the
   active tab, with the tags of the host window. A window that is in that
   host window already stays. *)
Definition add_to (w : nat) (i : option nat) (h : host) : host :=
  let at_ := match i with Some i => i | None => S (active (tb h)) end in
  Host (hid h) (key h) (htag h) (insert (tb h) w at_).
Definition add (ws : world) (id w : nat) (i : option nat) : world :=
  if existsb (fun h => (hid h =? id) && has w h) ws then ws
  else map (fun h => if hid h =? id then add_to w i h else h) (leave w ws).

(* host.find_for: the host window of the key that had the focus last, with
   the tags of the window when the policy says so, and visible (its tags
   are the current ones). *)
Definition joinable (p : policy) (k tag current : nat) (h : host) : bool :=
  can_merge (key h) k && (negb (join_same_tags p) || (htag h =? tag)) && (htag h =? current).
Definition find_for (p : policy) (ws : world) (k tag current : nat) : option host :=
  find (joinable p k tag current) ws.

(* Window.update_host(.join) for a new window w of the sandbox k with the
   tags tag: the host window of find_for, else a host window of its own with
   the identity next. *)
Definition join (p : policy) (ws : world) (next w k tag current : nat) : world :=
  match find_for p ws k tag current with
  | Some h => add ws (hid h) w None
  | None => ws ++ [Host next k tag (Tabs [w] 0)]
  end.

(* The host windows of the window w, and the tags of its host window. *)
Definition hosts_of (w : nat) (ws : world) : nat := length (filter (has w) ws).
Definition tags_of (w : nat) (ws : world) : list nat := map htag (filter (has w) ws).


(* tabs.merged_active, tabs.Tabs.merge and host.merge_into (HW22): the tabs
   ts of a host window, with its active tab a, go into the host window h at
   the gap i (at most at the end), in their order; the active tab of h is
   then that tab, at its index in h. *)
Definition merged_active (at_ a : nat) : nat := at_ + a.
Definition merge_into (ts : list nat) (a i : nat) (h : host) : host :=
  let j := Nat.min i (length (items (tb h))) in
  Host (hid h) (key h) (htag h)
       (Tabs (firstn j (items (tb h)) ++ ts ++ skipn j (items (tb h))) (merged_active j a)).

(* context.drop_window of a host window: the host window src, dropped at
   the gap i of the host window dst, goes, and dst takes its tabs. A drop
   on its own tab bar changes nothing. *)
Definition merge (ws : world) (src dst i : nat) : world :=
  if src =? dst then ws else
  match find (fun h => hid h =? src) ws with
  | None => ws
  | Some s => map (fun h => if hid h =? dst then merge_into (items (tb s)) (active (tb s)) i h else h)
                  (filter (fun h => negb (hid h =? src)) ws)
  end.

(* The floating state of a host window (HW1, HW21): a host window is tiled
   or floating with all its tabs. Here a window has its floating state, and
   a host window is its windows; the tags and the keys are left out. *)
Record fwindow := FWindow { wid : nat; floating : bool }.
Record fhost := FHost { fid : nat; wins : list fwindow }.

(* All the tabs of a host window have one floating state. *)
Definition uniform (h : fhost) : bool :=
  match wins h with
  | [] => true
  | w0 :: _ => forallb (fun w => Bool.eqb (floating w) (floating w0)) (wins h)
  end.

(* drag.moves_host, applied in seat.zig: the move of the pointer is of the
   host window (the press on the tag or on the empty part of the tab bar,
   the pointer binding, or a press on the title area of the bar while it
   shows the tabs of the host window: HW12), or of one tab (the press on a
   tab, or a drag of the title of a window in the bar). Shipped.v gives the
   decision of the code. *)
Inductive grip := on_tab | on_bar.
Definition grip_of (whole_host : bool) : grip := if whole_host then on_bar else on_tab.

(* host.set_floating: all the tabs take the state f and keep the host
   window. *)
Definition set_all (f : bool) (h : fhost) : fhost :=
  FHost (fid h) (map (fun w => FWindow (wid w) f) (wins h)).

(* window.set_floating of one window w (HW11): it leaves its host window,
   which goes when it was its last tab, and gets one of its own (the
   identity next) with the state f. *)
Definition set_one (f : bool) (w next : nat) (h : fhost) : list fhost :=
  let rest := filter (fun x => negb (wid x =? w)) (wins h) in
  (if length rest =? 0 then [] else [FHost (fid h) rest]) ++ [FHost next [FWindow w f]].

(* The new state f of a move by the pointer: the host window with all its
   tabs when the move is of the host window, else the window alone.
   window.float_from_drag floats (the pointer moved far enough, DR1) and
   context.drop_window at an edge of the output tiles (DR2). *)
Definition move_state (g : grip) (f : bool) (w next : nat) (h : fhost) : list fhost :=
  match g with
  | on_bar => [set_all f h]
  | on_tab => set_one f w next h
  end.
Definition drag_float (g : grip) := move_state g true.
Definition drop_tile (g : grip) := move_state g false.
(* Window.set_tag of the window w (HW23): the host window of w takes the
   tags tag with all its tabs, as host.set_tag does; when the policy says
   not (the code before HW23), w leaves its host window and joins on the
   new tags (next, k and current as in join). *)
Definition retag_host (w tag : nat) (h : host) : host :=
  if has w h then Host (hid h) (key h) tag (tb h) else h.
Definition retag (p : policy) (ws : world) (next w k tag current : nat) : world :=
  if retag_moves_host p then map (retag_host w tag) ws
  else join p (leave w ws) next w k tag current.

(* The maximized state of a host window (HW20): tabs.maximize_moves, applied
   in host.zig. Here a host window is the maximized state of each of its
   tabs, in their order, and its active tab; the host window is maximized
   when its active tab is (host.place). mv is the decision of the code
   (Shipped.v): from the state of the window that hides or leaves, the
   state of the window that shows, and of the one that hides. *)
Record mhost := MHost { maxed : list bool; mactive : nat }.

Definition drop_at {A : Type} (l : list A) (i : nat) : list A :=
  firstn i l ++ skipn (S i) l.

Definition host_maximized (h : mhost) : bool := nth (mactive h) (maxed h) false.

(* Only the active tab can be maximized: kwm never has a second maximized
   window on the same tags. *)
Definition only_active (h : mhost) : Prop :=
  forall i, i <> mactive h -> nth i (maxed h) false = false.

Fixpoint set_nth (l : list bool) (i : nat) (b : bool) : list bool :=
  match l, i with
  | [], _ => []
  | _ :: r, 0 => b :: r
  | x :: r, S k => x :: set_nth r k b
  end.

(* host.become_active through take_maximize: the tab j becomes the active
   tab (the focus of another tab or pane); the tab that hides takes the
   second value of mv, then the tab j the first one. The same tab: no
   change. *)
Definition take (mv : bool -> bool * bool) (h : mhost) (j : nat) : mhost :=
  if j =? mactive h then h
  else MHost (set_nth (set_nth (maxed h) (mactive h) (snd (mv (host_maximized h)))) j
                      (fst (mv (host_maximized h)))) j.

(* host.remove of the active tab, then Window.leave_host: the next tab
   (tabs.active_after_removal) shows and takes the first value of mv for
   the state of the tab that leaves; that tab is not maximized after
   leave_host (the second value of the pair here). A host window of one
   tab goes. *)
Definition leave_active (mv : bool -> bool * bool) (h : mhost) : option (mhost * bool) :=
  let len := length (maxed h) in
  match active_after_removal (mactive h) (mactive h) len with
  | None => None
  | Some a => Some (MHost (set_nth (drop_at (maxed h) (mactive h)) a (fst (mv (host_maximized h)))) a, false)
  end.
