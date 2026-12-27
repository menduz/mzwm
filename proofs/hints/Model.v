(* The labels of the keyboard hints of kwm (FEATURES.md KH4, KH5, KH6).

   An element is an ID and its path: the cell of its center in the grid of
   the output (a key from 0 to 29: row * 10 + column), then the cell in the
   grid of that cell, and so on. A label is a list of keys: a digit of the
   digit row (`D`, KH4) or a key of the key grid (`G`, KH5). *)

From Stdlib Require Import List Arith Lia Bool.
Import ListNotations.

Inductive key := D (n : nat) | G (n : nat).
Definition label := list key.

Definition elem := (nat * list nat)%type.
Definition id (e : elem) : nat := fst e.
Definition cell (e : elem) : nat := match snd e with [] => 0 | k :: _ => k end.
Definition inner (e : elem) : elem := (fst e, tl (snd e)).

(* The key grid: 3 rows of 10 keys. *)
Definition cols := 10.
Definition keys := 30.
(* The digit row: 1 to 9, then 0, as the places 0 to 9. *)
Definition digits := 10.
(* The depth of the grids: below it, the grids cannot separate elements. *)
Definition depth := 4.

(* ---------- The tabs (KH4) ---------- *)

(* A pane is the list of its tabs, in their order; the panes are in the
   order of reading. A pane without tabs gets no digit. *)
Definition tab_panes (ps : list (list elem)) := filter (fun p => 0 <? length p) ps.

(* The tab with the place t of the pane j: the digits j and t. *)
Fixpoint tabs_in (j t : nat) (p : list elem) : list (nat * label) :=
  match p with [] => [] | e :: r => (id e, [D j; D t]) :: tabs_in j (S t) r end.

(* The labels of the tabs of the pane j, and its tabs without a label. *)
Definition pane_labels (j : nat) (p : list elem) : list (nat * label) * list elem :=
  if digits <=? j then ([], p)
  else match p with
       | [e] => ([(id e, [D j])], [])
       | _ => (tabs_in j 0 (firstn digits p), skipn digits p)
       end.

Fixpoint panes_from (j : nat) (ps : list (list elem)) : list (nat * label) * list elem :=
  match ps with
  | [] => ([], [])
  | p :: r => let a := pane_labels j p in let b := panes_from (S j) r in
              (fst a ++ fst b, snd a ++ snd b)
  end.

(* 10 tabs or fewer: the tab i has the digit i. *)
Fixpoint tabs_from (i : nat) (ts : list elem) : list (nat * label) :=
  match ts with [] => [] | e :: r => (id e, [D i]) :: tabs_from (S i) r end.

(* The labels of the tabs, and the tabs without a digit label. *)
Definition tab_labels (ps0 : list (list elem)) : list (nat * label) * list elem :=
  let ps := tab_panes ps0 in
  if length (concat ps) <=? digits then (tabs_from 0 (concat ps), [])
  else panes_from 0 ps.

(* ---------- The grid (KH5) ---------- *)

Definition absd (a b : nat) := (a - b) + (b - a).
Definition dist (a b : nat) :=
  let r := absd (a / cols) (b / cols) in
  let c := absd (a mod cols) (b mod cols) in
  r * r + c * c.

(* The free key nearest to the cell c; the first one of the nearest. *)
Fixpoint nearest (c : nat) (free : list nat) : option nat :=
  match free with
  | [] => None
  | k :: rest =>
      match nearest c rest with
      | Some m => if dist c m <? dist c k then Some m else Some k
      | None => Some k
      end
  end.

(* An element is the owner of its cell when no element before it (of a
   higher priority) has that cell. *)
Fixpoint owners (seen : list nat) (cs : list nat) : list bool :=
  match cs with
  | [] => []
  | c :: t => negb (existsb (Nat.eqb c) seen) :: owners (c :: seen) t
  end.

Definition free0 (cs : list nat) : list nat :=
  filter (fun k => negb (existsb (Nat.eqb k) cs)) (seq 0 keys).

Fixpoint assign (hs : list (nat * bool)) (free : list nat) : list nat :=
  match hs with
  | [] => []
  | (c, true) :: t => c :: assign t free
  | (c, false) :: t =>
      match nearest c free with
      | Some k => k :: assign t (remove Nat.eq_dec k free)
      | None => c :: assign t free
      end
  end.

(* 30 elements or fewer: one key each. The owner of a cell gets its key,
   the others the free key nearest to their cell, in the order of
   priority. *)
Definition matching (cs : list nat) : list nat := assign (combine cs (owners [] cs)) (free0 cs).

(* Elements that the grids cannot separate: the labels of one length, in
   the order of priority (the first key changes first). *)
Fixpoint number (len i : nat) : list nat :=
  match len with 0 => [] | S l => i mod keys :: number l (i / keys) end.

Fixpoint width_go (fuel len n : nat) : nat :=
  match fuel with
  | 0 => len
  | S f => if n <=? keys ^ len then len else width_go f (S len) n
  end.
Definition width (n : nat) := width_go n 1 n.

Fixpoint enum_from (w i : nat) (es : list elem) : list (nat * label) :=
  match es with [] => [] | e :: r => (id e, map G (number w i)) :: enum_from w (S i) r end.
Definition enumerate (es : list elem) := enum_from (width (length es)) 0 es.

Definition in_cell (k : nat) (es : list elem) := filter (fun e => cell e =? k) es.

(* All elements are in one cell: that grid separates nothing. *)
Definition one_cell (es : list elem) :=
  forallb (fun e => forallb (fun x => cell e =? cell x) es) es.

Fixpoint grid (fuel : nat) (es : list elem) : list (nat * label) :=
  if length es <=? keys
  then combine (map id es) (map (fun k => [G k]) (matching (map cell es)))
  else match fuel with
       | 0 => enumerate es
       | S f =>
           if one_cell es then grid f (map inner es) else
           flat_map (fun k =>
             match in_cell k es with
             | [e] => [(id e, [G k])]
             | g => map (fun l => (fst l, G k :: snd l)) (grid f (map inner g))
             end) (seq 0 keys)
       end.

(* ---------- All labels ---------- *)

(* The tabs first; the tabs without a digit label come before the other
   elements, in the order of priority. *)
Definition hints (ps : list (list elem)) (others : list elem) : list (nat * label) :=
  let t := tab_labels ps in fst t ++ grid depth (snd t ++ others).

(* ---------- The properties ---------- *)

Definition prefix (a b : label) := exists s, b = a ++ s.

(* No label is the start of another label (also not equal to it). *)
Definition prefix_free (ls : list label) :=
  ForallOrdPairs (fun a b => ~ prefix a b /\ ~ prefix b a) ls.

(* The paths of the elements name cells of the grid. *)
Definition valid (es : list elem) := Forall (fun e => Forall (fun k => k < keys) (snd e)) es.
