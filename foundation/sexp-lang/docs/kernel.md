# Kernel reference

This is the reference of `sexp-lang.kernel`, the native namespace of the language
(SEXP-LANG-ADR-0002). It is a [native interface](language.md#native-interfaces), without
version, that OCaml hosts take from `Sexp_kernel.interface`. Modules
[refer its names implicitly](language.md#resolution-of-symbols).

The values, equality, canonical order, numbers and printing that the natives rely on are those of
the [language reference](language.md).

## Conventions

- Names and meanings follow Clojure where they coincide.
- Sequences are strict: there is no lazy sequence, and a native that returns a sequence returns a
  list.
- Indices and counts are exact integers. An integer that does not fit the host's native integer is
  out of bounds where an index is expected.
- Strings are indexed by Unicode scalar value.

### Sequence view

A value is seqable when it has a sequence view:

| Value | Sequence view |
|---|---|
| list | itself |
| vector | its items |
| map | its entries as vectors `[k v]`, in canonical order |
| set | its items in canonical order |
| `nil` | empty |

A string is not seqable, as there is no character type; `codepoints` gives its scalar values.

### Argument errors

An argument of the wrong kind is a `:type` error with the text
`NAME: argument N: expected WHAT, got TYPE`.

- N counts from 1.
- TYPE is the result of `type` without its colon: `nil`, `boolean`, `integer`, `ratio`, `double`,
  `string`, `keyword`, `symbol`, `list`, `vector`, `map`, `set`, `function`, `error`, or the name
  of an opaque type.
- WHAT is the word given in the tables below: `a number`, `an integer`, `a string`, `a keyword`,
  `a symbol`, `a function`, `a map`, `a set`, `a vector`, `a list`, `an error`, `a boolean`,
  `a sequence` (seqable), `a collection` (list, vector, map, set or `nil`), `a name` (string,
  symbol or keyword), `a map or nil`, `an error or nil`, or the other words of the tables.
- The kinds of all arguments are checked first, left to right, before anything is computed:
  `(/ 1 0 "a")` and `(< 2 1 "a")` are `:type` errors for argument 3. The first offending argument
  is reported.
- A count check with its own message (`hash-map`, `assoc`) comes before the kinds.

### Other errors

| Category | Message | Raised when |
|---|---|---|
| `:type` | `hash-map: expected an even number of arguments, got N` | `hash-map` gets an odd count |
| `:type` | `assoc: expected a value for each key` | `assoc` gets an incomplete pair |
| `:type` | `sort: the comparator's result: expected a number or a boolean, got TYPE` | a comparator returns something else |
| `:out-of-bounds` | `NAME: index I is out of bounds for a TYPE of N items` | an index is outside a list or vector |
| `:out-of-bounds` | `NAME: index I is out of bounds for a TYPE of N characters` | an index is outside a string |
| `:out-of-bounds` | `subs: range START..END is out of bounds for a string of N characters` | a range of `subs` is invalid |
| `:out-of-bounds` | `subvec: range START..END is out of bounds for a vector of N items` | a range of `subvec` is invalid |
| `:out-of-bounds` | `pop: the TYPE is empty` | `pop` gets an empty list or vector |
| `:arithmetic` | `division by zero` | an exact number is divided by zero |
| `:arithmetic` | `floor: not a finite number` | `floor` gets a `NaN` or an infinity |
| `:not-orderable` | `not orderable: …` | a non-orderable value is compared, sorted, or used as a key or item |

"items" and "characters" are always plural. In the two-argument forms of `subs` and `subvec`,
END is the count. Among several non-orderable values, the first met left to right is reported.

The evaluator checks the count of arguments against the declared [arities](#natives)
([calls](language.md#calls)).

### Purity, limits and callbacks

- Every native is pure and deterministic.
- A native ticks the budget in its loops and reserves what it allocates in proportion to its
  input. A limit reached inside a native ends the evaluation as that
  [limit failure](language.md#limits).
- A call made by `apply`, `reduce` or `sort` is a call made by a native: it counts one level of
  depth and is never a tail call. Deep recursion through `apply` ends as a depth limit.

## Natives

Arities: `n` is exactly n, `n+` at least n, `m-n` a range. The "Arguments" column gives WHAT for
each argument that is restricted; an argument it does not name accepts any value.

### Types, equality and order

| Name | Arity | Arguments | Result |
|---|---|---|---|
| `type` | 1 | | `:nil` `:boolean` `:integer` `:ratio` `:double` `:string` `:keyword` `:symbol` `:list` `:vector` `:map` `:set` `:function` `:error`, or the keyword of an opaque type's name |
| `=` | 1+ | | `true` when every argument equals the next ([equality](language.md#equality)) |
| `compare` | 2 | | `-1`, `0` or `1` in the [canonical order](language.md#canonical-order); `:not-orderable` |
| `identical?` | 2 | | `true` for the same function, error or opaque value; for data, the same as `=` |

`identical?` on opaque values is identity: two values made separately are different even when
their type's equality says they are equal.

### Numbers

All arguments are `a number` unless stated.

| Name | Arity | Arguments | Result |
|---|---|---|---|
| `+` | 0+ | | the sum, `0` with none |
| `*` | 0+ | | the product, `1` with none |
| `-` | 1+ | | the negation of one argument, else left-to-right subtraction |
| `/` | 1+ | | the reciprocal of one argument, else left-to-right division; an exact divided by exact zero is `:arithmetic`; doubles follow IEEE |
| `quot` | 2 | `an integer` | the truncating quotient; a zero divisor is `:arithmetic` |
| `rem` | 2 | `an integer` | the remainder of `quot`, with the sign of the dividend; a zero divisor is `:arithmetic` |
| `mod` | 2 | `an integer` | the floored modulus, with the sign of the divisor; a zero divisor is `:arithmetic` |
| `<` `<=` `>` `>=` `==` | 1+ | | `true` when each adjacent pair satisfies the relation by mathematical value; any comparison with `NaN` is false |
| `double` | 1 | | the nearest double |
| `numerator` `denominator` | 1 | `an exact number` | that part; an integer has denominator `1` |
| `floor` | 1 | | the greatest integer not above the number, as an exact integer |
| `nan?` | 1 | | `true` for a `NaN`, `false` for every other number |
| `infinite?` | 1 | | `true` for an infinity, `false` for every other number |
| `parse-number` | 1 | `a string` | the number that the whole string denotes, or `nil` |

- Sums, products, differences and quotients are exact when all arguments are exact, else double
  ([conversion and division](language.md#conversion-comparison-and-division)).
- `+` and `*` fold left to right, two at a time. One argument is returned as it is: `(+ -0.0)`
  is `-0.0`.
- A relation with one argument is `true`, `(< ##NaN)` included.
- `parse-number` accepts the number literals of the reference's
  [Numbers](language.md#numbers) section only. `##Inf`, `##-Inf`, `##NaN`, a literal that the
  reader refuses and surrounding whitespace give `nil`.

### Strings and names

| Name | Arity | Arguments | Result |
|---|---|---|---|
| `str` | 0+ | | the concatenation: `nil` gives nothing, a string itself, any other value its canonical printing |
| `pr-str` | 0+ | | the canonical printings, separated by one space |
| `subs` | 2-3 | `a string`, `an integer`, `an integer` | `(subs s start)`, `(subs s start end)`: the characters from `start` (inclusive) to `end` (exclusive); `:out-of-bounds` unless `0 ≤ start ≤ end ≤ count` |
| `index-of` | 2-3 | `a string`, `a string`, `an integer` | `(index-of s sub)`, `(index-of s sub from)`: the index of the first occurrence at or after `from`, or `nil`; `from` outside `0..count` is `:out-of-bounds` |
| `codepoints` | 1 | `a string` | the vector of its Unicode scalar values, as integers |
| `from-codepoints` | 1 | `a sequence of Unicode scalar values` | the string of the integers of the sequence |
| `symbol` | 1 | `a name` | a string gives the symbol it names (a `/` separates a namespace as the reader does), a symbol is itself, a keyword gives the symbol of its name |
| `symbol` | 2 | `a string or nil`, `a string` | `(symbol ns name)`: the symbol of that namespace, or of none for `nil` |
| `keyword` | 1 | `a name` | as `symbol`, giving a keyword |
| `keyword` | 2 | `a string or nil`, `a string` | `(keyword ns name)`, as `symbol` |
| `name` | 1 | `a name` | the name part of a symbol or keyword, as a string; a string is itself |
| `namespace` | 1 | `a symbol or a keyword` | the namespace part, as a string, or `nil` |
| `gensym` | 0-1 | `a string` | a [generated symbol](language.md#generated-symbols) of the namespace being evaluated, with the base `g` or the given string |

- `from-codepoints` reports `a sequence of Unicode scalar values` and the type of the argument
  itself, whether the argument is not a sequence or one of its items is not a Unicode scalar
  value.
- A text that the reader would not read as that symbol, or the shape of a generated symbol, is a
  `:type` error with WHAT `a valid symbol name`; for `keyword`, `a valid keyword name`.
- A base of `gensym` that is not a valid symbol name without `/` or `#`, such as one that reads as
  something else (`nil`, `true`, `1`), is `a valid symbol name`.
- `symbol`, `keyword` and `gensym` accept no surrounding whitespace.

### Collections

`conj`, `assoc`, `dissoc`, `disj` and `pop` keep the metadata of the collection they update; every
other native that builds a collection gives it none.

| Name | Arity | Arguments | Result |
|---|---|---|---|
| `list` `vector` | 0+ | | a list, a vector of the arguments |
| `hash-set` | 0+ | | a set of the arguments; equal items collapse |
| `hash-map` | 0+ | | a map from alternating keys and values; a later equal key replaces an earlier one |
| `seq` | 1 | `a sequence` | the sequence view as a list, or `nil` when it is empty |
| `first` | 1 | `a sequence` | the first item of the sequence view, or `nil` |
| `rest` | 1 | `a sequence` | the sequence view without its first item, as a list; `()` when nothing remains |
| `cons` | 2 | any, `a sequence` | `(cons x coll)`: the list of `x` followed by the sequence view of `coll` |
| `count` | 1 | `a collection or a string` | the number of items (`0` for `nil`), or of characters of a string |
| `nth` | 2-3 | `a list or a vector`, `an integer` | the item at that index; out of range, the third argument when given, else `:out-of-bounds` |
| `get` | 2-3 | `a map, a set, a vector or nil` | the value of a key in a map, the item of a set equal to the key, the item at an integer index of a vector; otherwise the third argument or `nil` |
| `contains?` | 2 | `a map, a set, a vector or nil` | whether a map has the key, a set the item, a vector the index |
| `assoc` | 3+ | `a map, a vector or nil`; keys of a vector: `an integer` | a map (`nil` is the empty map) with the keys set to the values, or a vector with the indices set, an index equal to the count appending; pairs apply left to right |
| `dissoc` | 1+ | `a map or nil` | the map without the keys; `nil` for `nil` |
| `conj` | 1+ | `a collection`; items added to a map: `a map entry` | the collection with the items added, left to right |
| `disj` | 1+ | `a set or nil` | the set without the items; `nil` for `nil` |
| `keys` `vals` | 1 | `a map or nil` | the list of the keys or values, in canonical order of the keys; `nil` for an empty map or `nil` |
| `peek` | 1 | `a list, a vector or nil` | the last item of a vector, the first of a list; `nil` when empty or `nil` |
| `pop` | 1 | `a list, a vector or nil` | a vector without its last item, a list without its first; `nil` for `nil`; an empty one is `:out-of-bounds` |
| `subvec` | 2-3 | `a vector`, `an integer`, `an integer` | the vector from start (inclusive) to end (exclusive, by default the count); `:out-of-bounds` unless `0 ≤ start ≤ end ≤ count` |
| `vec` | 1 | `a sequence` | the vector of the sequence view |
| `reduce` | 2 | `a function`, `a sequence` | `(reduce f coll)`: the first item is the initial value and the others are folded; one item gives that item without calling `f`; an empty sequence gives `(f)` |
| `reduce` | 3 | `a function`, any, `a sequence` | `(reduce f init coll)`: `f` applied to the accumulator and each item of the sequence view, left to right; `init` when it is empty |
| `sort` | 1 | `a sequence` | the list of the items in canonical order; `:not-orderable` |
| `sort` | 2 | `a function`, `a sequence` | `(sort f coll)`: the list of the items ordered by the comparator `f` |
| `apply` | 2+ | `a function`, any…, `a sequence` | `(apply f a b … coll)`: calls `f` with the arguments followed by the sequence view of the last one |

- `conj` adds at the front of a list (`nil` is the empty list), at the end of a vector, or into a
  set. An item added to a map is a vector `[k v]` or a map to merge. `(conj coll)` is `coll`, and
  `nil` stays `nil`. In a map, `nil` is not a map entry: `(conj {} nil)` is a `:type` error.
- A lookup (`get`, `contains?`, `dissoc`, `disj`) with a non-orderable key in a map or set is
  `:not-orderable`. On `nil`, nothing is checked.
- On a vector, a key that is not an integer is absent for `get` and `contains?`, and a `:type`
  error (`an integer`) for `assoc`.
- A comparator returns a number (negative: first before second; zero: equal; positive: after) or
  a boolean (`true`: before; `false`: `(f b a)` then decides equal or after). The sort is stable.
  A comparator that returns `NaN` is unspecified.
- Which of two equal keys or items that print differently (`[1]` and `(1)`) a map or set keeps is
  unspecified.

### Errors and metadata

| Name | Arity | Arguments | Result |
|---|---|---|---|
| `error` | 3-4 | `a keyword`, `a string`, `a map or nil`, `an error or nil` | `(error category message data)`, `(error category message data cause)`: an error value; `nil` data is the empty map |
| `ex-info` | 2-3 | `a string`, `a map or nil`, `an error or nil` | `(ex-info message data)`, `(ex-info message data cause)`: as `error` with the category `:user` |
| `ex-message` `ex-data` `ex-category` | 1 | `an error` | that part of the error |
| `ex-cause` | 1 | `an error` | the cause, or `nil` |
| `ex-location` | 1 | `an error` | `{:source "…" :line N :column N}`, or `nil` |
| `ex-trace` | 1 | `an error` | the vector of frames, innermost first |
| `meta` | 1 | | the metadata map of a symbol or collection, or `nil`; `nil` for any other value |
| `with-meta` | 2 | `a symbol or a collection`, `a map or nil` | the value with its metadata replaced by the map, or removed by `nil`; `nil` is not a collection here |
| `macroexpand-1` | 1 | | for a list whose head resolves, in the namespace being evaluated and ignoring locals, to a macro: its expansion, once; otherwise the form itself |
| `macroexpand` | 1 | | `macroexpand-1` repeated while the form is a macro call, whatever the expansion equals; an endless expansion ends as a limit |

- `error` and `ex-info` build an error without raising it; `throw` raises it.
- A frame of `ex-trace` is `{:kind KIND, :label "…", :site SITE}`, KIND being `:call` or
  `:expansion` and SITE a location map as of `ex-location`, or `nil`.
- `(meta (with-meta x {}))` is `{}`.
- Whether an evaluated collection literal keeps its metadata is unspecified.

## Deliberate differences from Clojure

- Strings are not sequences.
- `get`, `nth`, `count`, `first` and the other natives are strict about the kinds they accept,
  instead of returning `nil`.
- `ex-message` and the like refuse a value that is not an error.
- Functions carry no metadata.
- `sort`, `keys`, `vals` and `seq` return lists.
- `error` exists to give a category.
- There are no characters, regular expressions, transients, `reduced`, bit operations or
  unchecked arithmetic.

## Conformance tests

The corpus `tests/corpus/kernel/*.cases` defines the behaviour of the interface: every native,
arity edge and argument kind, accepted and refused with the exact error; order and determinism;
numbers; callbacks that raise; and limits inside long-running natives.

- Each case is loaded as a module `(ns kernel.case {:sexp-lang/core false})` followed by the
  case's forms, through a resolver, with `Sexp_kernel.interface` as the only interface. A case
  can therefore use only the special forms and the kernel.
- The test target is `sexp-lang:kernel`. The [corpus README](../tests/corpus/kernel/README.md)
  describes the format of the cases.
