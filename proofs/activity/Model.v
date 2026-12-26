(* The activity of the windows of kwm: the decisions of src/lib/activity.zig,
   applied in context.zig and window.zig (FEATURES.md AC3, AC4, AC6, AC7).
   A window is its activity state; the tokens, the matching of the
   notifications, the drawing and the Wayland objects are not in the model
   (proof.json, "uncovered"). The names follow the code. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.

(* activity.Request: what a request to activate a window does. *)
Inductive request := present | attention | none.

(* activity.State: the idle inhibitors held, the count of the locks of the
   Inhibit portal, and the activity. The count is a nat: the u32 of the
   code saturates (proof.json, "uncovered"). *)
Record state := State { idle : bool; locks : nat; activity : bool }.

(* activity.Event *)
Inductive event :=
  | e_attention | e_notification | e_idle (held : bool)
  | e_lock_start | e_lock_end | e_focus.

(* The decisions of activity.step that Shipped.v reads from the code: the
   attention and the notification count only without the focus, the focus
   ends the activity, and the end of the busy state counts only without the
   focus. *)
Record policy := Policy { attention_unfocused : bool; focus_clears : bool; busy_end_unfocused : bool }.

Definition with_activity (s : state) (a : bool) : state := State (idle s) (locks s) a.

(* The change of the event, before the rule of the end of the busy state. *)
Definition apply_event (p : policy) (s : state) (e : event) (focused : bool) : state :=
  match e with
  | e_attention | e_notification =>
      if negb (attention_unfocused p) || negb focused then with_activity s true else s
  | e_idle held => State held (locks s) (activity s)
  | e_lock_start => State (idle s) (S (locks s)) (activity s)
  | e_lock_end => State (idle s) (pred (locks s)) (activity s)
  | e_focus => if focus_clears p then with_activity s false else s
  end.

(* activity.step with the busy function bz (activity.busy, Shipped.v). *)
Definition step (p : policy) (bz : state -> bool) (s : state) (e : event) (focused : bool) : state :=
  let n := apply_event p s e focused in
  if bz s && negb (bz n) && (negb (busy_end_unfocused p) || negb focused)
  then with_activity n true else n.

(* n lock_start events, then n lock_end events, without the focus. *)
Fixpoint repeat_step (p : policy) (bz : state -> bool) (e : event) (k : nat) (s : state) : state :=
  match k with
  | 0 => s
  | S k => repeat_step p bz e k (step p bz s e false)
  end.
