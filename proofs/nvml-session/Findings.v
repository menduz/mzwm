(* The findings: the policy of the code (Shipped.v, generated from
   src/lib/widgets/nvml.zig) against FEATURES.md WG11, and the traces. *)
From Stdlib Require Import Arith.PeanoNat Bool List.
Import ListNotations.
From NvmlSession Require Import Model Shipped Claims.

Theorem shipped_policy : shipped = wanted.
Proof. reflexivity. Qed.

(* F01, the first text of WG11: kwm opens NVML while a GPU is awake and
   keeps it open until the GPUs sleep. An open NVML uses the GPU, thus the
   driver never puts it in runtime D3, and the GPU stays awake for ever. *)
Definition keep_open : policy := Policy true true true false true.
Definition f01 : list event := [Tick true; Reading true true true; Sleep].

Example never_sleeps : awake (run_trace keep_open (start_state true) f01) = true.
Proof. reflexivity. Qed.

(* With the wanted policy, the same trace lets the GPU sleep. *)
Example sleeps_with_wanted : awake (run_trace wanted (start_state true) f01) = false.
Proof. reflexivity. Qed.

(* The hypotheses of the conditional claims hold for some states: the
   trace of each claim. *)
Example a_failure_then_the_same_failure :
  logs (run_trace wanted (start_state true)
          [Tick true; Reading true false true; Tick true; Reading true false true])
  = [NoDriver].
Proof. reflexivity. Qed.

Example a_failure_after_a_success :
  logs (run_trace wanted (start_state true)
          [Tick true; Reading true false true; Tick true; Reading true true true;
           Tick true; Reading true false true])
  = [NoDriver; NoDriver].
Proof. reflexivity. Qed.

Example no_library_for_ever :
  let s := run_trace wanted (start_state true)
             [Tick true; Reading false true true; Tick true; Reading true true true] in
  shown s = false /\ loads s = 1 /\ logs s = [NoLibrary].
Proof. repeat split. Qed.

Example a_read_failure :
  let s := run_trace wanted (start_state true) [Tick true; Reading true true false] in
  shown s = false /\ logs s = [ReadFailed] /\ open s = false.
Proof. repeat split. Qed.

Example one_reading_for_two_updates :
  pending (run_trace wanted (start_state true) [Tick true; Tick true]) = 1.
Proof. reflexivity. Qed.

Example no_reading_while_asleep :
  pending (run_trace wanted (start_state false) [Tick true]) = 0.
Proof. reflexivity. Qed.

Example no_gpus_before_a_reading : shown (start_state true) = false.
Proof. reflexivity. Qed.

Example a_reading_after_a_wake :
  pending (run_trace wanted (start_state false) [Wake; Tick true]) = 1.
Proof. reflexivity. Qed.
