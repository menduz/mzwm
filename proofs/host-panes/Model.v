(* The panes of a host window of kwm: the rules of src/lib/tabs/split_tree.zig
   and their application in src/wm/host.zig (FEATURES.md HW14 to HW20). A
   window is a nat; a pane has an id, its tabs and the active one; a split
   has an id, a layout, the share of its first node as the fraction num /
   den, and two nodes. The drawing of the rows and of the bands, the pointer
   and the outputs are not in the model (proof.json, "uncovered"). The names
   follow the code. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

Inductive layout := Horizontal | Vertical.

(* split_tree.Tree: Node, Pane and Split. *)
Inductive tree :=
  | Pane (id : nat) (tabs : list nat) (active : nat)
  | Split (id : nat) (lay : layout) (num den : nat) (left right : tree).

Inductive direction := Left | Right | Up | Down | Center.

(* split_tree.layout_of and first_of. *)
Definition layout_of (d : direction) : layout :=
  match d with Left | Right => Horizontal | _ => Vertical end.
Definition first_of (d : direction) : bool :=
  match d with Left | Up => true | _ => false end.

(* The panes of the tree, from the left or the top; the tabs of all its
   panes in that order; the count of panes. *)
Fixpoint panes (t : tree) : list nat :=
  match t with
  | Pane id _ _ => [id]
  | Split _ _ _ _ l r => panes l ++ panes r
  end.
Fixpoint tabs_of (t : tree) : list nat :=
  match t with
  | Pane _ tabs _ => tabs
  | Split _ _ _ _ l r => tabs_of l ++ tabs_of r
  end.
Definition pane_count (t : tree) : nat := length (panes t).

(* Tree.find_pane: the tabs and the active tab of the pane p. *)
Fixpoint find_pane (t : tree) (p : nat) : option (list nat * nat) :=
  match t with
  | Pane id tabs a => if id =? p then Some (tabs, a) else None
  | Split _ _ _ _ l r => match find_pane l p with Some x => Some x | None => find_pane r p end
  end.

(* Tree.first_pane. *)
Fixpoint first_pane (t : tree) : nat :=
  match t with
  | Pane id _ _ => id
  | Split _ _ _ _ l _ => first_pane l
  end.

(* Tree.split at the pane p (HW18): the new pane nid with the tabs ts and
   the active tab a takes the side d, with the share num / den of the
   place; the pane keeps the rest. The node of the pane becomes the split
   sid. *)
Fixpoint split (t : tree) (p : nat) (d : direction) (num den sid nid : nat) (ts : list nat) (a : nat) : tree :=
  match t with
  | Pane id tabs act =>
      if id =? p then
        let old := Pane id tabs act in
        let added := Pane nid ts a in
        if first_of d then Split sid (layout_of d) num den added old
        else Split sid (layout_of d) (den - num) den old added
      else t
  | Split id lay n dn l r => Split id lay n dn (split l p d num den sid nid ts a) (split r p d num den sid nid ts a)
  end.

(* Tree.remove (HW19): the pane p goes, and its sibling takes the place of
   their split. The root pane stays: the host window goes (host.remove). *)
Definition is_pane (t : tree) (p : nat) : bool :=
  match t with Pane id _ _ => id =? p | _ => false end.
Fixpoint remove (t : tree) (p : nat) : tree :=
  match t with
  | Pane _ _ _ => t
  | Split id lay n dn l r =>
      if is_pane l p then r
      else if is_pane r p then l
      else Split id lay n dn (remove l p) (remove r p)
  end.

(* Tree.sibling: the other node of the split of the pane p. *)
Fixpoint sibling (t : tree) (p : nat) : option tree :=
  match t with
  | Pane _ _ _ => None
  | Split _ _ _ _ l r =>
      if is_pane l p then Some r
      else if is_pane r p then Some l
      else match sibling l p with Some s => Some s | None => sibling r p end
  end.

(* host.zig: the focused pane f (HW17). The window of the host window in
   the layout is the active tab of the focused pane. *)
Definition active_window (t : tree) (f : nat) : option nat :=
  match find_pane t f with
  | Some (tabs, a) => nth_error tabs a
  | None => None
  end.

(* host.activate: the focus of the window w (HW17): its pane is the focused
   one, and w its active tab. *)
Fixpoint pane_of (t : tree) (w : nat) : option nat :=
  match t with
  | Pane id tabs _ => if existsb (Nat.eqb w) tabs then Some id else None
  | Split _ _ _ _ l r => match pane_of l w with Some x => Some x | None => pane_of r w end
  end.
Fixpoint index_of (w : nat) (l : list nat) : nat :=
  match l with
  | [] => 0
  | x :: r => if x =? w then 0 else S (index_of w r)
  end.
Fixpoint activate_in (t : tree) (w : nat) : tree :=
  match t with
  | Pane id tabs a => if existsb (Nat.eqb w) tabs then Pane id tabs (index_of w tabs) else t
  | Split id lay n dn l r => Split id lay n dn (activate_in l w) (activate_in r w)
  end.
Definition activate (t : tree) (f w : nat) : tree * nat :=
  match pane_of t w with
  | Some p => (activate_in t w, p)
  | None => (t, f)
  end.

(* host.remove: the focus after the pane p goes (HW19): the first pane of
   its sibling when p had the focus, else the same pane. *)
Definition focus_after (t : tree) (p f : nat) : nat :=
  if f =? p then match sibling t p with Some s => first_pane s | None => f end else f.

(* The places of the panes (HW15, split_tree.slots): a rect, and the size
   of the first side of a split of size with a band of gap: round(num / den
   x (size - gap)), round half up. *)
Record rect := Rect { rx : nat; ry : nat; rw : nat; rh : nat }.
Definition first_size (size gap num den : nat) : nat :=
  (2 * (size - gap) * num + den) / (2 * den).
Fixpoint slots (t : tree) (r : rect) (gap : nat) : list (nat * rect) :=
  match t with
  | Pane id _ _ => [(id, r)]
  | Split _ Horizontal n dn l r' =>
      let lw := first_size (rw r) gap n dn in
      slots l (Rect (rx r) (ry r) lw (rh r)) gap
      ++ slots r' (Rect (rx r + lw + gap) (ry r) (rw r - lw - gap) (rh r)) gap
  | Split _ Vertical n dn l r' =>
      let lh := first_size (rh r) gap n dn in
      slots l (Rect (rx r) (ry r) (rw r) lh) gap
      ++ slots r' (Rect (rx r) (ry r + lh + gap) (rw r) (rh r - lh - gap)) gap
  end.

(* split_tree.drop_direction (HW18): the nearest edge of a pane of w x h to
   the point (x, y), or the center when the point is zone percent or more
   from every edge. The distances are fractions of the width or the height:
   here all over w * h. On a tie, the left and the right come first. The
   Zig returns the center for a pane without width or height before it
   divides; here the distances of such a pane are 0, thus the center too. *)
Definition drop_direction (x y w h zone : nat) : direction :=
  let l := x * h in
  let r := (w - x) * h in
  let t := y * w in
  let b := (h - y) * w in
  let m := Nat.min (Nat.min l t) (Nat.min r b) in
  if zone * w * h <=? m * 100 then Center
  else if m =? l then Left
  else if m =? r then Right
  else if m =? t then Up
  else Down.

(* split_tree.drop_part (HW18): the part of a pane of w x h that a drop in
   the direction d gives, with the share num / den (the overlay). *)
Definition drop_part (d : direction) (w h num den : nat) : rect :=
  let pw := (2 * w * num + den) / (2 * den) in
  let ph := (2 * h * num + den) / (2 * den) in
  match d with
  | Left => Rect 0 0 pw h
  | Right => Rect (w - pw) 0 pw h
  | Up => Rect 0 0 w ph
  | Down => Rect 0 (h - ph) w ph
  | Center => Rect 0 0 w h
  end.

(* split_tree.ratio_at (HW15): the share of the first side after a drag of
   the band to pos, in a split of size with a band of gap, each side at
   least min. The shares are in per mille here: lo = min(500, 1000 min /
   avail), hi = max(500, 1000 - 1000 min / avail), the wanted share clamped
   between them. *)
Definition ratio_at (pos size gap min : nat) : nat :=
  let avail := size - gap in
  if avail =? 0 then 500 else
  let lo := Nat.min 500 (1000 * min / avail) in
  let hi := Nat.max 500 (1000 - 1000 * min / avail) in
  let want := 1000 * (2 * pos - gap) / (2 * avail) in
  Nat.max lo (Nat.min hi want).
