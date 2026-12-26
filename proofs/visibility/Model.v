(* The visibility of a window of kwm: is_visible_in and shows_in_host of
   src/wm/window.zig, with the rules that put a window in a host window
   (tabs.hosted) and the two rules of FEATURES.md HW1 and HW11 that the code
   does not have yet: a sticky window is never in a host window, and a
   swallowed window leaves its host window (the swallower takes its tab).
   The policy holds these two decisions; Shipped.v gives the values of the
   code. A window is a nat; a tag mask is one value: the tags of a window,
   and a host window shows when its tags are the current ones. The join of a
   new window, the order of the focus stack, the outputs, the floating state
   and the geometry are left out (proof.json, "uncovered"). *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

(* The attributes of a window that the decision reads. on_host: the window
   runs on the host (its cgroup is in no sandbox slice and it has no
   security context, FEATURES.md HW1); sandbox: it is in a verified
   sandbox. *)
Record win := Win {
  wtag : nat; sticky : bool; swallowed : bool;
  ssd : bool; sandbox : bool; on_host : bool; warning : bool }.
Definition attrs := nat -> win.

(* The two decisions. repaired: FEATURES.md HW1 and HW11. *)
Record policy := Policy { hosted_not_sticky : bool; swallow_leaves_host : bool }.
Definition repaired : policy := Policy true true.

(* tabs.hosted, with the values of window.host_candidate: a window of a
   sandbox, or a window of the host (HW1). *)
Definition hosted (p : policy) (w : win) : bool :=
  ssd w && (sandbox w || on_host w) && negb (warning w) && (negb (hosted_not_sticky p) || negb (sticky w)).

(* host.zig: a host window has its tags and its tabs, with the active one. *)
Record host := Host { htag : nat; items : list nat; active : nat }.
Definition world := list host.

Definition has (w : nat) (h : host) : bool := existsb (Nat.eqb w) (items h).
Definition active_item (h : host) : nat := nth (active h) (items h) 0.

(* window.shows_in_host: the active tab of its host window, or in none. *)
Definition shows_in_host (ws : world) (w : nat) : bool :=
  forallb (fun h => negb (has w h) || (active_item h =? w)) ws.

(* window.is_visible_in, on the output whose tags are current. *)
Definition visible (A : attrs) (ws : world) (current w : nat) : bool :=
  (sticky (A w) || (wtag (A w) =? current)) && negb (swallowed (A w)) && shows_in_host ws w.

(* The attributes after a change of one window. *)
Definition with_swallowed (a : win) (b : bool) : win :=
  Win (wtag a) (sticky a) b (ssd a) (sandbox a) (on_host a) (warning a).
Definition with_sticky (a : win) (b : bool) : win :=
  Win (wtag a) b (swallowed a) (ssd a) (sandbox a) (on_host a) (warning a).
Definition with_tag (a : win) (t : nat) : win :=
  Win t (sticky a) (swallowed a) (ssd a) (sandbox a) (on_host a) (warning a).
Definition update (A : attrs) (w : nat) (f : win -> win) : attrs :=
  fun x => if x =? w then f (A x) else A x.

Fixpoint index_of (w : nat) (l : list nat) : option nat :=
  match l with
  | [] => None
  | x :: r => if x =? w then Some 0 else option_map S (index_of w r)
  end.
Definition insert_at (l : list nat) (i x : nat) : list nat :=
  firstn i l ++ x :: skipn i l.

(* tabs.active_after_removal (proofs/host-tabs proves it). *)
Definition active_after_removal (active index len : nat) : option nat :=
  if len =? 1 then None
  else if active <? index then Some active
  else if active =? index then Some (Nat.min index (len - 2))
  else Some (active - 1).

(* host.remove: the window leaves its host window; an empty one goes. *)
Definition leave_host (w : nat) (h : host) : list host :=
  match index_of w (items h) with
  | None => [h]
  | Some i =>
      match filter (fun x => negb (x =? w)) (items h) with
      | [] => []
      | l => [Host (htag h) l
                (match active_after_removal (active h) i (length (items h)) with
                 | Some a => a | None => 0 end)]
      end
  end.
Definition leave (w : nat) (ws : world) : world := flat_map (leave_host w) ws.

(* window.swallow: m swallows t and takes its tags. With swallow_leaves_host,
   m takes the tab of t, in its place, as the active tab (HW11); else, as
   the code, m joins after t and t stays a tab. *)
Definition replace_in (h : host) (t m : nat) : host :=
  match index_of t (items h) with
  | None => h
  | Some i => Host (htag h) (map (fun x => if x =? t then m else x) (items h)) i
  end.
Definition insert_after (h : host) (t m : nat) : host :=
  match index_of t (items h) with
  | None => h
  | Some i => Host (htag h) (insert_at (items h) (S i) m) (S i)
  end.
Definition swallow_attrs (A : attrs) (t m : nat) : attrs :=
  update (update A t (fun a => with_swallowed a true)) m (fun a => with_tag a (wtag (A t))).
Definition swallow_world (p : policy) (ws : world) (t m : nat) : world :=
  map (fun h => if swallow_leaves_host p then replace_in h t m else insert_after h t m) ws.

(* window.unswallow: t comes back with the tags of m. With
   swallow_leaves_host, t is a tab after m again, and the active tab stays. *)
Definition insert_after_keep (h : host) (m t : nat) : host :=
  match index_of m (items h) with
  | None => h
  | Some i => Host (htag h) (insert_at (items h) (S i) t)
                   (if active h <=? i then active h else S (active h))
  end.
Definition unswallow_attrs (A : attrs) (t m : nat) : attrs :=
  update A t (fun a => with_tag (with_swallowed a false) (wtag (A m))).
Definition unswallow_world (p : policy) (ws : world) (t m : nat) : world :=
  if swallow_leaves_host p then map (fun h => insert_after_keep h m t) ws else ws.

(* A press on the tab w: it is the active tab of its host window. *)
Definition activate (ws : world) (w : nat) : world :=
  map (fun h => match index_of w (items h) with
                | Some i => Host (htag h) (items h) i
                | None => h end) ws.

(* toggle_sticky. With hosted_not_sticky, a window that becomes sticky
   leaves its host window, and a window that stops being sticky gets one of
   its own (HW11). *)
Definition sticky_attrs (A : attrs) (w : nat) (b : bool) : attrs :=
  update A w (fun a => with_sticky a b).
Definition make_sticky_world (p : policy) (ws : world) (w : nat) : world :=
  if hosted_not_sticky p then leave w ws else ws.
Definition unmake_sticky_world (p : policy) (A : attrs) (ws : world) (w : nat) : world :=
  if hosted_not_sticky p && hosted p (sticky_attrs A w false w)
  then ws ++ [Host (wtag (A w)) [w] 0] else ws.

(* The invariant of HW2 and HW11: a tab is not swallowed, not sticky, and
   has the tags of its host window. *)
Definition inv (A : attrs) (ws : world) : Prop :=
  forall h w, In h ws -> In w (items h) ->
    swallowed (A w) = false /\ sticky (A w) = false /\ wtag (A w) = htag h.

(* One host window per window (proofs/host-tabs): the tabs of all the host
   windows are distinct. *)
Definition tabs_nodup (ws : world) : Prop := NoDup (concat (map items ws)).
