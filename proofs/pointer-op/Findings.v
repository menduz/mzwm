(* The findings: the policy of the code (Shipped.v, generated from seat.zig
   and window.zig) against FEATURES.md DR7, and the traces. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From PointerOp Require Import Model Shipped Claims.

(* The code after the repair: op_delta and op_release act on the window of
   the operation of the seat, and the close of a window cancels its
   operation. The traces below give the policy of before explicitly. *)
Theorem shipped_policy : shipped = repaired.
Proof. reflexivity. Qed.

(* Two tabs of a host window: the window 1 (fullscreen, hidden) and the
   window 2 (active, focused). *)
Definition s0 : state := start_state [1; 2] (Some 2).

(* F01, the trace of the crash of 2026-12-24: the press on the tab of 1
   starts a move of 1 and focuses it; 1 closes, and the focus goes to 2;
   the next pointer motion gives op_delta to 2, which has no operation. *)
Example crash_after_close :
  delta (Policy false false) (close (Policy false false) (start s0 1) 1) = Crash.
Proof. reflexivity. Qed.

(* With the repaired policy, the close cancels the operation: the motion
   changes nothing, and the next manage sequence ends the operation. *)
Example repaired_after_close :
  delta repaired (close repaired (start s0 1) 1) = Ignored /\
  owner (close repaired (start s0 1) 1) = None /\
  running (manage (close repaired (start s0 1) 1)) = false.
Proof. repeat split. Qed.

(* F02: the focus goes to another window during the operation (sloppy
   focus, a key binding): the next op_delta crashes with the code; with the
   repaired policy it acts on the window of the operation. *)
Example crash_after_refocus :
  delta (Policy false false) (refocus (start s0 1) 2) = Crash.
Proof. reflexivity. Qed.

Example repaired_after_refocus :
  delta repaired (refocus (start s0 1) 2) = Ok.
Proof. reflexivity. Qed.

(* F02, the release: with the code, the release on another focused window
   gives no .stop, and river keeps the operation after the manage sequence. *)
Example release_misses :
  running (manage (release (Policy false false) (refocus (start s0 1) 2))) = true.
Proof. reflexivity. Qed.

(* The normal trace with the repaired policy: the release, then the manage
   sequence; no window owns an operation, and a new one can start. *)
Example release_then_start :
  let s := manage (release repaired (start s0 1)) in
  running s = false /\ ops s = [] /\ running (start s 2) = true.
Proof. intro s. repeat split. Qed.
