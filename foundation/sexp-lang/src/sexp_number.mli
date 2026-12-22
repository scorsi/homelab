(** Numbers of the common language (SEXP-LANG-ADR-0001): exact integers of any
    size, exact ratios that are always reduced, and IEEE 754 doubles.

    This module links only the OCaml standard library. Operations whose cost
    grows with the size of their operands take the budget and tick it. *)

module Integer : sig
  type t

  val zero : t
  val one : t
  val of_int : int -> t

  (** [None] when the value does not fit an OCaml [int]. *)
  val to_int : t -> int option

  (** -1, 0 or 1. *)
  val sign : t -> int
  val negate : t -> t
  val abs : t -> t
  val compare : t -> t -> int
  val equal : t -> t -> bool
  val add : Sexp_budget.t -> t -> t -> t
  val sub : Sexp_budget.t -> t -> t -> t
  val mul : Sexp_budget.t -> t -> t -> t

  (** [divmod b n d] is [(q, r)] with [n = q * d + r], [q] truncated toward
      zero and [r] of the sign of [n] (or zero), [|r| < |d|].
      Raises [Division_by_zero] when [d] is zero. *)
  val divmod : Sexp_budget.t -> t -> t -> t * t

  (** Greatest common divisor, never negative; [gcd 0 0 = 0]. *)
  val gcd : Sexp_budget.t -> t -> t -> t

  (** [of_decimal b s] reads an optional sign and one or more decimal digits,
      leading zeros included; [None] for anything else. The grammar of
      literals belongs to the reader. *)
  val of_decimal : Sexp_budget.t -> string -> t option

  (** Decimal digits, with [-] for a negative value; no [+], no leading zero. *)
  val to_decimal : Sexp_budget.t -> t -> string
end

(** Invariants: a [Ratio (n, d)] is reduced with [d > 1], so an integral value
    is always an [Integer]. Values are built by the functions below only. *)
type t = private
  | Integer of Integer.t
  | Ratio of Integer.t * Integer.t
  | Double of float

val integer : Integer.t -> t
val of_int : int -> t

(** [ratio b n d] is the exact value [n / d], reduced, with the sign carried by
    the numerator. Raises [Division_by_zero] when [d] is zero. *)
val ratio : Sexp_budget.t -> Integer.t -> Integer.t -> t

val double : float -> t

(** True for integers and ratios. *)
val is_exact : t -> bool

val negate : t -> t

(** Arithmetic. Two exact operands give an exact result; a double operand
    gives a double, the exact operand being converted with {!to_double}.
    [div] of an exact by an exact zero raises [Division_by_zero]; with a double
    operand it follows IEEE 754. *)
val add : Sexp_budget.t -> t -> t -> t
val sub : Sexp_budget.t -> t -> t -> t
val mul : Sexp_budget.t -> t -> t -> t
val div : Sexp_budget.t -> t -> t -> t

(** The nearest double, ties to even. A value beyond the finite range gives
    the infinity of its sign, as IEEE rounding does. A double is returned
    unchanged. *)
val to_double : Sexp_budget.t -> t -> float

(** The exact value of a finite double; [None] for an infinity or NaN.
    Both zeros give the integer 0. An exact value is returned unchanged. *)
val to_exact : Sexp_budget.t -> t -> t option

(** Compare mathematical values, never rounding an exact one: [Some c] with
    [c] negative, zero or positive; [None] when either is NaN. [-0.0], [0.0]
    and the integer 0 compare equal; an infinity is beyond every exact. *)
val compare : Sexp_budget.t -> t -> t -> int option

(** [double_of_decimal s] is the double nearest to the decimal number [s],
    ties to even; it may be an infinity, and [-0] gives [-0.0]. The grammar is
    [[+-]? D+ (. D+)? ([eE] [+-]? D+)?] with [D] a decimal digit: a point has
    digits on both sides. Raises [Invalid_argument] for anything else. *)
val double_of_decimal : string -> float

(** [shortest_decimal x], for a finite non-zero [x], is [(digits, e)]: the
    decimal number [d1.d2…dn × 10^e], without sign and with [d1] and [dn]
    non-zero, that reads back as [|x|] with {!double_of_decimal} using the
    fewest digits [n]; among those of [n] digits, the nearest to [|x|], and on
    a tie the one whose last digit is even.
    Raises [Invalid_argument] for zero, an infinity or NaN. *)
val shortest_decimal : float -> string * int
