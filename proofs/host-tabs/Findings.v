(* The finding F01 and the edges of the decisions. Shipped.v is generated
   from src/kwm/host.zig: the policy of the code. *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.
From HostTabs Require Import Model Shipped Claims.

(* The code joins only a host window with the tags of the new window. *)
Theorem shipped_policy : join_same_tags shipped = true.
Proof. reflexivity. Qed.

(* F01: before the repair, a new window of the sandbox 1 with the tags 2 (a
   window rule) joined the host window of the sandbox on the visible tags 1,
   and took the tags 1: the rule was lost, and the window never showed on its
   tags. The host window 0 of the sandbox 1 on the tags 1 holds the window
   10; the window 20 arrives with the tags 2 while the tags 1 show. *)
Definition one_host : world := [Host 0 1 1 (Tabs [10] 0)].

Example join_takes_other_tags :
  tags_of 20 (join (Policy false) one_host 1 20 1 2 1) = [1].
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

(* A window on new tags (set_tag: leave, then join there): on an empty tag
   it gets a host window of its own with the new tags, and the host window
   it left keeps its other tab; on tags with a host window of its sandbox
   that show, it joins that one. *)
Example retag_joins_or_own :
  let ws := [Host 0 1 1 (Tabs [10; 20] 1); Host 1 1 2 (Tabs [30] 0)] in
  map (fun h => (hid h, htag h, items (tb h))) (join shipped (leave 20 ws) 2 20 1 3 3)
    = [(0, 1, [10]); (1, 2, [30]); (2, 3, [20])] /\
  map (fun h => (hid h, htag h, items (tb h))) (join shipped (leave 20 ws) 2 20 1 2 2)
    = [(0, 1, [10]); (1, 2, [30; 20])].
Proof. split; reflexivity. Qed.

(* A step forward from the last tab is the first tab. *)
Example step_wraps : step_forward (Tabs [1; 2; 3] 2) 1 = 0 /\ step_forward (Tabs [1; 2; 3] 0) 2 = 2.
Proof. split; reflexivity. Qed.
