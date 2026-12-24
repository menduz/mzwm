(* The tabs of the host windows of kwm: the rules of src/kwm/tabs.zig and
   their application to the windows in src/kwm/host.zig. A window is a nat; a
   tag mask is a nat, one value: the tags of a window, and a host window
   shows when its tags are the current ones. The outputs, the geometry, the
   order of the focus stack and the drawing are not in the model (proof.json,
   "uncovered"). The names follow the code. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

(* tabs.Candidate and tabs.hosted: is a window in a host window. Tiled or
   floating: the floating state is not in the model (proof.json,
   "uncovered"). *)
Record candidate := Candidate { ssd : bool; sandbox : bool; warning : bool }.
Definition hosted (c : candidate) : bool := ssd c && sandbox c && negb (warning c).

(* tabs.can_merge: the keys are the names of the sandboxes. *)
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

(* The decision of host.find_for that the finding F01 is about: a new window
   joins only a host window with its own tags. Shipped.v gives the value of
   the code. *)
Record policy := Policy { join_same_tags : bool }.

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
