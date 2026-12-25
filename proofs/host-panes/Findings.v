(* The edges of the decisions of the panes, as the Zig tests of
   split_tree.zig see them. No open finding: the model came before the
   code. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From HostPanes Require Import Model Claims.

(* A drop at the right of the pane 1 with the window 10: the pane 3 with
   the window 20 at the right, half and half (num / den = 1 / 2); then a
   drop below the pane 3 with a quarter: the pane 5 below it, the pane 3
   keeps three quarters. The tree of the Zig test "slots". *)
Definition two : tree := split (Pane 1 [10] 0) 1 Right 1 2 2 3 [20] 0.
Definition three : tree := split two 3 Down 1 4 4 5 [30; 31] 1.

(* A drop at the left or above: the new pane is the first node, with the
   share; at the right or below, the second, with the rest. *)
Example split_left_and_up :
  split (Pane 1 [10] 0) 1 Left 1 4 2 3 [20] 0 = Split 2 Horizontal 1 4 (Pane 3 [20] 0) (Pane 1 [10] 0) /\
  split (Pane 1 [10] 0) 1 Up 1 4 2 3 [20] 0 = Split 2 Vertical 1 4 (Pane 3 [20] 0) (Pane 1 [10] 0) /\
  split (Pane 1 [10] 0) 1 Down 1 4 2 3 [20] 0 = Split 2 Vertical 3 4 (Pane 1 [10] 0) (Pane 3 [20] 0).
Proof. repeat split. Qed.

Example split_right_then_down :
  two = Split 2 Horizontal 1 2 (Pane 1 [10] 0) (Pane 3 [20] 0) /\
  three = Split 2 Horizontal 1 2 (Pane 1 [10] 0) (Split 4 Vertical 3 4 (Pane 3 [20] 0) (Pane 5 [30; 31] 1)) /\
  panes three = [1; 3; 5] /\ tabs_of three = [10; 20; 30; 31] /\
  find_pane three 5 = Some ([30; 31], 1).
Proof. repeat split. Qed.

(* The places of the three panes in 104 x 84 with a band of 4: 50 at the
   left, then at the right 60 above and 20 below, as the Zig test. *)
Example slots_of_three :
  slots three (Rect 0 0 104 84) 4 =
    [(1, Rect 0 0 50 84); (3, Rect 54 0 50 60); (5, Rect 54 64 50 20)].
Proof. reflexivity. Qed.

(* The removal of the pane 3 gives its place to the pane 5; the removal of
   the pane 5 leaves the pane 1; the root pane stays (the host window goes,
   host.remove). The focus goes with it: from the pane 3 to the pane 5,
   and from the pane 5 to the pane 1. *)
Example remove_edges :
  remove three 3 = Split 2 Horizontal 1 2 (Pane 1 [10] 0) (Pane 5 [30; 31] 1) /\
  remove (remove three 3) 5 = Pane 1 [10] 0 /\
  remove (Pane 1 [10] 0) 1 = Pane 1 [10] 0 /\
  focus_after three 3 3 = 5 /\
  focus_after three 3 1 = 1 /\
  focus_after (remove three 3) 5 5 = 1 /\
  sibling three 1 = Some (Split 4 Vertical 3 4 (Pane 3 [20] 0) (Pane 5 [30; 31] 1)).
Proof. repeat split. Qed.

(* The focus of the window 30: the pane 5, and the window 30 is the window
   of the host window in the layout (HW17). *)
Example activate_edges :
  activate three 1 30 = (Split 2 Horizontal 1 2 (Pane 1 [10] 0) (Split 4 Vertical 3 4 (Pane 3 [20] 0) (Pane 5 [30; 31] 0)), 5) /\
  active_window (fst (activate three 1 30)) (snd (activate three 1 30)) = Some 30 /\
  active_window three 5 = Some 31 /\
  (* A window that is no tab of the list has the index of its end. *)
  index_of 9 [1; 2] = 2 /\ index_of 2 [1; 2] = 1.
Proof. repeat split. Qed.

(* The drop directions of the Zig test: the nearest edge, or the center;
   every drop splits with a zone of 50; a tie goes to the left. *)
Example drop_direction_edges :
  drop_direction 10 50 100 100 30 = Left /\
  drop_direction 90 50 100 100 30 = Right /\
  drop_direction 50 10 100 100 30 = Up /\
  drop_direction 50 90 100 100 30 = Down /\
  drop_direction 50 50 100 100 30 = Center /\
  drop_direction 30 40 100 100 30 = Center /\
  drop_direction 49 50 100 100 50 = Left /\
  drop_direction 10 10 100 100 30 = Left /\
  drop_direction 1 1 0 0 30 = Center /\
  drop_direction 1 1 0 5 30 = Center /\
  drop_direction 1 1 5 0 30 = Center.
Proof. repeat split. Qed.

(* The parts of the overlay (HW18): the right 40 % of 100 x 50, the upper
   half, the lower half, the whole pane at the center. *)
Example drop_part_edges :
  drop_part Left 100 50 2 5 = Rect 0 0 40 50 /\
  drop_part Right 100 50 2 5 = Rect 60 0 40 50 /\
  drop_part Up 100 50 1 2 = Rect 0 0 100 25 /\
  drop_part Down 100 50 1 2 = Rect 0 25 100 25 /\
  drop_part Center 100 50 1 2 = Rect 0 0 100 50.
Proof. repeat split. Qed.

(* The ratio of a band dragged to the middle, to the left end and past the
   right end of a split of 104 with a band of 4 and sides of 40 at least:
   one half, 40 / 100, 60 / 100; a split without room: the middle. *)
Example ratio_at_edges :
  ratio_at 52 104 4 40 = 500 /\
  ratio_at 0 104 4 40 = 400 /\
  ratio_at 200 104 4 40 = 600 /\
  ratio_at 5 3 4 40 = 500 /\
  ratio_at 10 64 4 40 = 500 /\
  (* A wide split: the band at 600 of 1000 gives 600 per mille. *)
  ratio_at 600 1000 4 40 = 600.
Proof. repeat split. Qed.

(* The first side of a split: 50 of 104 with a band of 4 at one half, 0
   when the place is smaller than the band. *)
Example first_size_edges :
  first_size 104 4 1 2 = 50 /\ first_size 2 4 1 2 = 0 /\ first_size 104 4 3 4 = 75.
Proof. repeat split. Qed.
