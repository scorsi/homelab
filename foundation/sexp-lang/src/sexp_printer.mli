(** Canonical printing of data values (SEXP-LANG-ADR-0001).

    Reading a printed value with the data profile gives an equal value, and
    printing that value again gives the same bytes. Annotations are not
    printed. Printing counts one nesting level of the budget per collection.
    - [nil], [true], [false].
    - Integers in decimal; ratios as [N/D].
    - Doubles: [##NaN], [##Inf], [##-Inf], [0.0], [-0.0]; otherwise an optional
      [-] and the digits of {!Sexp_number.shortest_decimal}, with [e] its
      exponent: when [-7 <= e <= 20], positional notation with at least one
      digit on each side of the point ([1.0], [0.001], [123456789.0], [1.5]);
      otherwise [D.DDDeN] with at least one digit after the point and the
      exponent without [+] or leading zero ([1.0e21], [1.5e-8]).
    - Strings between double quotes. A double quote and a backslash are each
      preceded by a backslash; line feed, tab and carriage return are written
      as backslash n, t and r; the other characters below U+0020, and U+007F,
      as backslash u00XX with lower-case hexadecimal digits; every other character as its UTF-8 bytes.
    - Keywords as [:name] or [:namespace/name]; symbols as [name] or
      [namespace/name].
    - [(a b)], [[a b]], [{k v k v}] and [#{a b}], with one space between items
      and no comma; [()], [[]], [{}] and [#{}] when empty. Maps and sets in
      canonical order.
    - Values that are not data print in a form the reader refuses: a function
      as [#<fn NAME>], or [#<fn>] without a name; an error as
      [#<error CATEGORY: MESSAGE>], the category printed as a keyword without
      its colon and the message as is; an opaque value as [#<NAME TEXT>],
      or [#<NAME>] when its text is empty. *)

val print : Sexp_budget.t -> Buffer.t -> Sexp_value.t -> unit
val to_string : Sexp_budget.t -> Sexp_value.t -> string

(** Each value on its own line, each line ended by a line feed. *)
val document : Sexp_budget.t -> Sexp_value.t list -> string
