(* The focus through the panes of kwm (FEATURES.md HW25): focus_iter with
   panes = true. A window that shows is the count of its panes: a host
   window with panes has two or more, any other window one. The list of the
   windows that show is in the order of the layout (FO2, context.zig): the
   model leaves out how FO2 finds them (the tags, the output, skip). A place
   of the focus is a window and a pane of it, both from 0. pane_step and
   pane_entry are those of src/lib/tabs/split_tree.zig; cycle is
   focus_iter of src/wm/context.zig with the wrap around of FO2. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

(* split_tree.pane_step: the next pane forward, the previous one backward;
   None past the last or the first pane: the focus goes to a window. *)
Definition pane_step (index count : nat) (forward : bool) : option nat :=
  if forward then (if index + 1 <? count then Some (index + 1) else None)
  else match index with 0 => None | S i => Some i end.

(* split_tree.pane_entry: the pane that a step into a window focuses: the
   first one forward, the last one backward. *)
Definition pane_entry (count : nat) (forward : bool) : nat :=
  if forward then 0 else count - 1.

(* The next or the previous window of FO2, around the end. One window: the
   same window. *)
Definition next_window (len w : nat) (forward : bool) : nat :=
  if forward then (S w) mod len else (w + len - 1) mod len.

Definition panes_of (ws : list nat) (w : nat) : nat := nth w ws 1.

(* focus_iter with panes: a step through the panes of the window, else to
   the next or the previous window, at its entry pane. *)
Definition cycle (ws : list nat) (w p : nat) (forward : bool) : nat * nat :=
  match pane_step p (panes_of ws w) forward with
  | Some p' => (w, p')
  | None =>
      let w' := next_window (length ws) w forward in
      (w', pane_entry (panes_of ws w') forward)
  end.

(* A place of the focus: a window of the list and one of its panes. Each
   window has a pane at least. *)
Definition valid (ws : list nat) (w p : nat) : Prop :=
  w < length ws /\ p < panes_of ws w.
Definition counts_pos (ws : list nat) : Prop := forall c, In c ws -> 1 <= c.

(* The rank of a place in the one cycle of all panes: the panes of the
   windows before it, then its pane. *)
Fixpoint before (ws : list nat) (w : nat) : nat :=
  match ws, w with
  | _, 0 => 0
  | [], _ => 0
  | c :: rest, S w' => c + before rest w'
  end.
Definition total (ws : list nat) : nat := fold_right Nat.add 0 ws.
Definition rank (ws : list nat) (w p : nat) : nat := before ws w + p.
