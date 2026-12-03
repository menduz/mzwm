(* notification_cmp of dunst with sort = update: a negative result puts a
   first. The timestamps are gint64 microseconds; the function returns int. *)
From Stdlib Require Import ZArith Lia.
Local Open Scope Z_scope.

(* The conversion of a 64-bit difference to a 32-bit int (GCC: modulo 2^32). *)
Definition wrap32 (z : Z) : Z := (z + 2 ^ 31) mod 2 ^ 32 - 2 ^ 31.

Definition cmp_update (subtracts : bool) (ta tb : Z) : Z :=
  if subtracts then wrap32 (tb - ta)
  else match Z.compare tb ta with Lt => -1 | Eq => 0 | Gt => 1 end.

Theorem compare_newer_first ta tb : cmp_update false ta tb < 0 <-> tb < ta.
Proof. unfold cmp_update. destruct (Z.compare_spec tb ta); lia. Qed.

(* A difference that fits in an int keeps its value; the repair gives -1, 0
   or 1, as (b > a) - (b < a) in C. *)
Example compare_values :
  wrap32 5 = 5 /\ wrap32 (-5) = -5 /\
  cmp_update false 5 3 = -1 /\ cmp_update false 3 3 = 0 /\ cmp_update false 3 5 = 1.
Proof. repeat split. Qed.
