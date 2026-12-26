(* When the temperature widget of kwm reads NVML (FEATURES.md WG11):
   src/lib/widgets/nvml.zig (tick, done, read). At each update, the main
   thread asks for a reading (tick); the thread of NVML loads the library
   one time, opens NVML, reads the GPUs and closes it (read); the main
   thread then shows the GPUs or logs the cause (done). A reading is one
   step here: the thread runs it between two updates. The driver puts the
   GPU in runtime D3 only while no program uses it: here, while NVML is not
   open in kwm (the other programs are the events wake and sleep). The
   policy holds the five decisions of the code; Shipped.v gives their
   values. The names of the GPUs and the temperatures are left out
   (proof.json, "uncovered"). *)
From Stdlib Require Import Arith.PeanoNat Bool List Lia.
Import ListNotations.

Record policy := Policy {
  guard_awake : bool;      (* tick: no reading while the GPUs sleep *)
  one_at_a_time : bool;    (* tick: no second reading while one runs *)
  load_once : bool;        (* read: dlopen one time *)
  close_each_read : bool;  (* read: nvmlShutdown after each nvmlInit *)
  log_once : bool }.       (* done: a cause again is not logged again *)
Definition wanted : policy := Policy true true true true true.

Inductive cause := NoLibrary | NoDriver | ReadFailed.
Inductive outcome := Ok | Failed (c : cause).
Inductive library := Untried | Loaded | Missing.

Definition cause_eqb (a b : cause) : bool :=
  match a, b with
  | NoLibrary, NoLibrary | NoDriver, NoDriver | ReadFailed, ReadFailed => true
  | _, _ => false
  end.

(* pending: the readings that the main thread asked for (busy is
   pending > 0). shown: the widget shows GPUs. logged: State.logged. logs:
   the causes that kwm logged, the last first. lib: the Library of the
   thread. open: NVML is open in kwm. awake: the GPU is not in runtime D3.
   loads: the calls of dlopen. *)
Record state := State {
  pending : nat; shown : bool; logged : option cause; logs : list cause;
  lib : library; open : bool; awake : bool; loads : nat }.

Definition start_state (a : bool) : state :=
  State 0 false None [] Untried false a 0.

(* tick: `enabled` is the option nvidia_smi. *)
Definition tick (p : policy) (s : state) (enabled : bool) : state :=
  if negb enabled || (guard_awake p && negb (awake s)) then
    State (pending s) false (logged s) (logs s) (lib s) (open s) (awake s) (loads s)
  else if one_at_a_time p && (0 <? pending s) then s
  else State (S (pending s)) (shown s) (logged s) (logs s) (lib s) (open s) (awake s) (loads s).

(* The thread: the library, NVML and the outcome. dlopen gives lib_ok,
   nvmlInit init_ok, the count of the GPUs read_ok. An NVML that is still
   open (a policy without close_each_read) needs no nvmlInit. *)
Definition run (p : policy) (s : state) (lib_ok init_ok read_ok : bool)
  : library * nat * bool * outcome :=
  let try := match lib s with Untried => true | _ => negb (load_once p) end in
  let l := if try then (if lib_ok then Loaded else Missing) else lib s in
  let n := if try then S (loads s) else loads s in
  match l with
  | Missing => (l, n, open s, Failed NoLibrary)
  | _ =>
    if negb (open s || init_ok) then (l, n, false, Failed NoDriver)
    else (l, n, negb (close_each_read p), if read_ok then Ok else Failed ReadFailed)
  end.

(* done: show the GPUs, or log the cause. *)
Definition finish (p : policy) (o : outcome) (lg : option cause) (ls : list cause)
  : bool * option cause * list cause :=
  match o with
  | Ok => (true, None, ls)
  | Failed c =>
    let again := match lg with Some d => cause_eqb c d | None => false end in
    (false, Some c, if log_once p && again then ls else c :: ls)
  end.

(* A reading: the thread runs one of the pending readings, then done.
   Without a pending reading nothing happens. *)
Definition reading (p : policy) (s : state) (lib_ok init_ok read_ok : bool) : state :=
  match pending s with
  | 0 => s
  | S k =>
    let '(l, n, o, out) := run p s lib_ok init_ok read_ok in
    let '(sh, lg, ls) := finish p out (logged s) (logs s) in
    State k sh lg ls l o (awake s || o) n
  end.

Definition the_outcome (p : policy) (s : state) (lib_ok init_ok read_ok : bool) : outcome :=
  let '(_, _, _, out) := run p s lib_ok init_ok read_ok in out.

(* The other programs: a program uses the GPU (wake), or the driver puts it
   in runtime D3 (sleep), only while no program uses it. *)
Definition wake (s : state) : state :=
  State (pending s) (shown s) (logged s) (logs s) (lib s) (open s) true (loads s).
Definition sleep (s : state) : state :=
  State (pending s) (shown s) (logged s) (logs s) (lib s) (open s) (open s) (loads s).

Inductive event :=
  | Tick (enabled : bool)
  | Reading (lib_ok init_ok read_ok : bool)
  | Wake
  | Sleep.

Definition step (p : policy) (s : state) (e : event) : state :=
  match e with
  | Tick en => tick p s en
  | Reading a b c => reading p s a b c
  | Wake => wake s
  | Sleep => sleep s
  end.

Definition run_trace (p : policy) (s : state) (es : list event) : state :=
  fold_left (step p) es s.

Inductive reachable (p : policy) : state -> Prop :=
  | r_start : forall a, reachable p (start_state a)
  | r_step : forall s e, reachable p s -> reachable p (step p s e).
