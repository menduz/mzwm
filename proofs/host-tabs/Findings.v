(* The finding F01 and the edges of the decisions. Shipped.v is generated
   from src/wm/host.zig: the policy of the code. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From HostTabs Require Import Model Shipped Claims.

(* The code joins only a host window with the tags of the new window. *)
Theorem shipped_policy : join_same_tags shipped = true.
Proof. reflexivity. Qed.

(* The code moves the host window with all its tabs on a change of the tags
   of a tab (HW23). *)
Theorem shipped_retag : retag_moves_host shipped = true.
Proof. reflexivity. Qed.

(* F01: before the repair, a new window of the sandbox 1 with the tags 2 (a
   window rule) joined the host window of the sandbox on the visible tags 1,
   and took the tags 1: the rule was lost, and the window never showed on its
   tags. The host window 0 of the sandbox 1 on the tags 1 holds the window
   10; the window 20 arrives with the tags 2 while the tags 1 show. *)
Definition one_host : world := [Host 0 1 1 (Tabs [10] 0)].

Example join_takes_other_tags :
  tags_of 20 (join (Policy false true) one_host 1 20 1 2 1) = [1].
Proof. reflexivity. Qed.

(* With the policy of the code, the window gets a host window of its own
   with its tags, and the host window of the tags 1 keeps its one tab. *)
Example join_keeps_rule_tags :
  tags_of 20 (join shipped one_host 1 20 1 2 1) = [2] /\
  map (fun h => items (tb h)) (join shipped one_host 1 20 1 2 1) = [[10]; [20]].
Proof. split; reflexivity. Qed.

(* A new window on the visible tags joins the host window of its sandbox,
   after the active tab, as the active tab. *)
Example join_on_same_tags :
  let ws := join shipped [Host 0 1 1 (Tabs [10; 11] 0)] 1 20 1 1 1 in
  map (fun h => (items (tb h), active (tb h))) ws = [([10; 20; 11], 1)].
Proof. reflexivity. Qed.

(* A window of another sandbox, or on other tags, never joins. *)
Example join_other_sandbox :
  map hid (join shipped one_host 7 20 2 1 1) = [0; 7].
Proof. reflexivity. Qed.

(* The edges of the removal: the first of three tabs closes while the last
   is active, the active middle tab closes, the active last tab closes. *)
Example removal_edges :
  active_after_removal 2 0 3 = Some 1 /\
  active_after_removal 1 1 3 = Some 1 /\
  active_after_removal 2 2 3 = Some 1 /\
  active_after_removal 0 0 1 = None.
Proof. repeat split. Qed.

(* The edges of a drop: the gap before the first tab, the gap after the
   last tab, and the gaps around the tab itself. *)
Example move_edges :
  items (move (Tabs [1; 2; 3; 4] 0) 0 4) = [2; 3; 4; 1] /\
  items (move (Tabs [2; 3; 4; 1] 3) 2 0) = [4; 2; 3; 1] /\
  move (Tabs [4; 2; 3; 1] 0) 1 2 = Tabs [4; 2; 3; 1] 1.
Proof. repeat split. Qed.

(* A drop of a window from another host window: it leaves that one (which
   goes when it was its last tab) and is the active tab of the target, at
   the gap of the drop, with the tags of the target. *)
Example drop_moves_between_hosts :
  let ws := [Host 0 1 1 (Tabs [10; 11] 1); Host 1 1 1 (Tabs [20] 0)] in
  map (fun h => (hid h, items (tb h), active (tb h))) (add ws 0 20 (Some 1))
  = [(0, [10; 20; 11], 1)] /\
  hosts_of 20 (add ws 0 20 (Some 1)) = 1 /\ hosts_of 10 (add ws 0 20 (Some 1)) = 1.
Proof. repeat split. Qed.

(* The last tab goes: no tab, and the active index 0, as Tabs.remove in Zig
   (the host window goes: host.remove). *)
Example removal_of_last : remove (Tabs [5] 0) 0 = Tabs [] 0.
Proof. reflexivity. Qed.

(* A host window on tags that do not show is never joined (find_for:
   visible), and a new host window shows its one tab. *)
Example join_hidden_tags :
  map hid (join shipped one_host 1 20 1 1 2) = [0; 1] /\
  map (fun h => active (tb h)) (join shipped one_host 1 20 1 2 1) = [0; 0].
Proof. split; reflexivity. Qed.

(* A window on new tags (set_tag, HW23): its host window takes the tags
   with all its tabs, the active tab stays active, and it stays a host
   window of its own next to a host window of its sandbox on those tags
   (no join). Before HW23 the window left and joined there: the policy
   (Policy true false) of the code of that time. *)
Example retag_moves_host_with_tabs :
  let ws := [Host 0 1 1 (Tabs [10; 20] 1); Host 1 1 2 (Tabs [30] 0)] in
  map (fun h => (hid h, htag h, items (tb h), active (tb h))) (retag shipped ws 2 20 1 2 2)
    = [(0, 2, [10; 20], 1); (1, 2, [30], 0)] /\
  map (fun h => (hid h, htag h, items (tb h))) (retag (Policy true false) ws 2 20 1 2 2)
    = [(0, 1, [10]); (1, 2, [30; 20])].
Proof. split; reflexivity. Qed.

(* A step forward from the last tab is the first tab. *)
Example step_wraps : step_forward (Tabs [1; 2; 3] 2) 1 = 0 /\ step_forward (Tabs [1; 2; 3] 0) 2 = 2.
Proof. split; reflexivity. Qed.


(* The merge of a host window (HW22). The code: tabs.merged_active. *)
Theorem shipped_merged_active : forall at_ a, shipped_merged_active at_ a = merged_active at_ a.
Proof. reflexivity. Qed.

(* A host window of one tab merges as the drop of its window: the host
   window 0 with the window 10 dropped at the gap 1 of the host window 1 is
   the drop of the window 10 there. *)
Example merge_one_is_drop :
  let ws := [Host 0 1 1 (Tabs [10] 0); Host 1 1 1 (Tabs [20; 21] 1)] in
  merge ws 0 1 1 = add ws 1 10 (Some 1) /\
  map (fun h => (items (tb h), active (tb h))) (merge ws 0 1 1) = [([20; 10; 21], 1)].
Proof. split; reflexivity. Qed.

(* The edges of a merge: the first gap, the gap past the end, the active
   tab of the moved host window stays active, and the tags of the target. *)
Example merge_edges :
  merge_into [10; 11] 1 0 (Host 5 1 3 (Tabs [20; 21] 0)) = Host 5 1 3 (Tabs [10; 11; 20; 21] 1) /\
  merge_into [10; 11] 0 9 (Host 5 1 3 (Tabs [20; 21] 1)) = Host 5 1 3 (Tabs [20; 21; 10; 11] 2) /\
  map (fun h => (hid h, items (tb h), active (tb h)))
      (merge [Host 0 1 1 (Tabs [10; 11; 12] 2); Host 1 1 1 (Tabs [20] 0); Host 2 1 1 (Tabs [30] 0)] 0 1 0)
    = [(1, [10; 11; 12; 20], 2); (2, [30], 0)].
Proof. repeat split. Qed.

(* The move of a host window (HW21). The code decides: the press was not on
   a tab, and not on the title of a window in the bar; from the bar, the
   move is of the host window only while the bar shows the tabs of the host
   window (HW12: it is maximized or fills the output). *)
Theorem shipped_whole_host_iff : forall tab bar bar_tabs,
  shipped_whole_host tab bar bar_tabs = true <-> tab = false /\ (bar = false \/ bar_tabs = true).
Proof. intros [] [] []; simpl; intuition (try discriminate; auto). Qed.

(* The edges of a drag: the host window of two tabs by its tag floats with
   both; by a tab, that tab floats alone and the other stays tiled; a lone
   tab by its tab is a host window of its own either way; a drop at an edge
   tiles both; a drag of the title of a window in the bar moves the window
   alone; a drag from the bar while it shows the tabs of the host window
   (HW12) floats both, in their host window. *)
Example drag_edges :
  drag_float (grip_of (shipped_whole_host false false false)) 1 9 (FHost 0 [FWindow 1 false; FWindow 2 false])
    = [FHost 0 [FWindow 1 true; FWindow 2 true]] /\
  drag_float (grip_of (shipped_whole_host true false false)) 1 9 (FHost 0 [FWindow 1 false; FWindow 2 false])
    = [FHost 0 [FWindow 2 false]; FHost 9 [FWindow 1 true]] /\
  drag_float (grip_of (shipped_whole_host true false false)) 1 9 (FHost 0 [FWindow 1 false])
    = [FHost 9 [FWindow 1 true]] /\
  drop_tile (grip_of (shipped_whole_host false false false)) 1 9 (FHost 0 [FWindow 1 true; FWindow 2 true])
    = [FHost 0 [FWindow 1 false; FWindow 2 false]] /\
  drag_float (grip_of (shipped_whole_host false true false)) 1 9 (FHost 0 [FWindow 1 false; FWindow 2 false])
    = [FHost 0 [FWindow 2 false]; FHost 9 [FWindow 1 true]] /\
  drag_float (grip_of (shipped_whole_host false true true)) 1 9 (FHost 0 [FWindow 1 false; FWindow 2 false])
    = [FHost 0 [FWindow 1 true; FWindow 2 true]].
Proof. repeat split. Qed.

(* The drag of a tab in the bar of a maximized host window (HW21): the
   press on a tab moves the tab alone, also in the bar; the press on the
   tag or on the empty part of the bar moves the host window. Two tabs: the
   tab floats alone and the other stays in the host window; a lone tab: its
   window floats in a host window of its own, as the host window would. *)
Example bar_tab_edges :
  shipped_whole_host true true true = false /\
  shipped_whole_host false true true = true /\
  drag_float (grip_of (shipped_whole_host true true true)) 1 9 (FHost 0 [FWindow 1 false; FWindow 2 false])
    = [FHost 0 [FWindow 2 false]; FHost 9 [FWindow 1 true]] /\
  drag_float (grip_of (shipped_whole_host true true true)) 1 9 (FHost 0 [FWindow 1 false])
    = [FHost 9 [FWindow 1 true]].
Proof. repeat split. Qed.

(* tabs.maximize_moves as the code has it: the window that shows takes the
   state of the window that hides, which is not maximized (HW20). *)
Theorem shipped_maximize_moves_spec : forall p, shipped_maximize_moves p = (p, false).
Proof. reflexivity. Qed.

Theorem shipped_take_keeps_maximized : forall h j,
  j < length (maxed h) -> host_maximized (take shipped_maximize_moves h j) = host_maximized h.
Proof. exact (take_keeps_maximized shipped_maximize_moves shipped_maximize_moves_spec). Qed.

Theorem shipped_take_only_active : forall h j,
  only_active h -> mactive h < length (maxed h) -> j < length (maxed h) ->
  only_active (take shipped_maximize_moves h j).
Proof. exact (take_only_active shipped_maximize_moves shipped_maximize_moves_spec). Qed.

Theorem shipped_leave_keeps_maximized : forall h h' b,
  mactive h < length (maxed h) -> leave_active shipped_maximize_moves h = Some (h', b) ->
  host_maximized h' = host_maximized h /\ b = false.
Proof. exact (leave_keeps_maximized shipped_maximize_moves shipped_maximize_moves_spec). Qed.

Theorem shipped_leave_only_active : forall h h' b,
  only_active h -> mactive h < length (maxed h) -> leave_active shipped_maximize_moves h = Some (h', b) ->
  only_active h'.
Proof. exact (leave_only_active shipped_maximize_moves). Qed.

(* The edges of the maximized state: a maximized host window of three tabs
   shows its third tab, still maximized, and then that tab leaves: the
   the second tab shows, maximized. *)
Example maximize_edges :
  take shipped_maximize_moves (MHost [true; false; false] 0) 2 = MHost [false; false; true] 2 /\
  leave_active shipped_maximize_moves (MHost [false; false; true] 2) = Some (MHost [false; true] 1, false) /\
  take shipped_maximize_moves (MHost [false; false] 0) 1 = MHost [false; false] 1.
Proof. repeat split. Qed.
