(* The interactive pointer operation of a seat of kwm: seat.zig (op_start,
   op_end, the events op_delta and op_release of river) and the close of a
   window (window.zig destroy). River runs an operation from
   op_start_pointer until op_end in a manage sequence; it sends op_delta for
   each pointer motion and op_release when the buttons go up, and it does
   not end the operation when a window closes. The policy holds the two
   decisions of FEATURES.md DR7: an event of the operation acts on the
   window that owns it (not on the focused window), and the close of that
   window cancels the operation. Shipped.v gives the values of the code. A
   window is a nat. The geometry of a move or a resize, the drop and the
   key bindings are left out (proof.json, "uncovered"). *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

Record policy := Policy { target_by_seat : bool; cancel_on_close : bool }.
Definition repaired : policy := Policy true true.

(* The state. running: river runs an operation. owner: the window that
   started it (seat.op). ops: the windows whose operator is not none.
   alive: the windows. focus: ctx.focused_window. stopping: the window
   with a .stop event for the next manage sequence (op_release). ending:
   op_end waits for the next manage sequence (the cancel of a close). *)
Record state := State {
  running : bool; owner : option nat; ops : list nat; alive : list nat;
  focus : option nat; stopping : option nat; ending : bool }.

Definition start_state (ws : list nat) (f : option nat) : state :=
  State false None [] ws f None false.

Definition has (w : nat) (l : list nat) : bool := existsb (Nat.eqb w) l.
Definition without (w : nat) (l : list nat) : list nat :=
  filter (fun x => negb (x =? w)) l.
Definition eq_opt (a : option nat) (w : nat) : bool :=
  match a with Some v => v =? w | None => false end.

(* A press on a decoration, or a pointer binding: the window gets the focus
   and op_start_pointer starts the operation. River ignores a second
   operation; the seat refuses it. *)
Definition start (s : state) (w : nat) : state :=
  if running s then s
  else State true (Some w) (w :: ops s) (alive s) (Some w) (stopping s) (ending s).

(* The window that the handlers of op_delta and op_release act on. *)
Definition target (p : policy) (s : state) : option nat :=
  if target_by_seat p then owner s else focus s.

Inductive outcome := Ok | Ignored | Crash.

(* op_delta. The code before the repair took `ctx.focused_window().?` (a
   panic without a focused window) and had `.none => unreachable` (a panic
   for a window without an operation). *)
Definition delta (p : policy) (s : state) : outcome :=
  if negb (running s) then Ignored else
  match target p s with
  | None => if target_by_seat p then Ignored else Crash
  | Some w => if has w (ops s) then Ok else Crash
  end.

(* op_release: the window of the operation gets a .stop event for the next
   manage sequence. A target without an operation gets nothing (`.none =>
   {}`): the operation goes on. *)
Definition release (p : policy) (s : state) : state :=
  if negb (running s) then s else
  match target p s with
  | Some w => if has w (ops s)
      then State (running s) (owner s) (ops s) (alive s) (focus s) (Some w) (ending s)
      else s
  | None => s
  end.

(* The close of w: the focus goes to the first other window, the operator
   goes with the window, and, with cancel_on_close, the operation of w ends
   at the next manage sequence. *)
Definition close (p : policy) (s : state) (w : nat) : state :=
  let alive' := without w (alive s) in
  let focus' := if eq_opt (focus s) w then hd_error alive' else focus s in
  let cancel := cancel_on_close p && eq_opt (owner s) w in
  State (running s) (if cancel then None else owner s) (without w (ops s)) alive'
        focus' (if eq_opt (stopping s) w then None else stopping s) (ending s || cancel).

(* The focus goes to v: sloppy focus, or a key binding, during the operation. *)
Definition refocus (s : state) (v : nat) : state :=
  State (running s) (owner s) (ops s) (alive s) (Some v) (stopping s) (ending s).

(* The manage sequence: the .stop event ends the operation (op_end), and a
   canceled operation ends. *)
Definition manage (s : state) : state :=
  match stopping s with
  | Some w => State false None (without w (ops s)) (alive s) (focus s) None false
  | None => if ending s
            then State false (owner s) (ops s) (alive s) (focus s) None false
            else s
  end.

(* The invariant of DR7: the window of the operation has the operation. *)
Definition inv (s : state) : Prop := forall w, owner s = Some w -> In w (ops s).
