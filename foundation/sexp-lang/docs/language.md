# Language reference

This covers source text, notations, numbers, values, equality and canonical order, canonical
printing, analysis and evaluation, special forms, calls, errors, limits and cancellation, and the
refusals. Macros and syntax-quote, namespaces, the kernel's natives and the standard library are
not described yet.

The language is the one of SEXP-LANG-ADR-0001; this reference specifies details within it.

## Source text and locations

- A source is a byte string that must be valid UTF-8. The first invalid byte is refused.
- A location is `SOURCE:LINE:COLUMN`. Lines and columns start at 1. Only LF ends a line. A column
  counts Unicode scalar values; a tab counts as one.
- Whitespace is space, tab, LF, CR, form feed, vertical tab and the comma.
- `;` starts a comment that ends at LF or end of input. CR does not end it.
- `#_` discards the next form, which must itself be valid for the profile.
- A token ends at whitespace, at end of input, or before one of
  ``( ) [ ] { } " ; @ ^ ` ~ \``.

Outside strings and comments:

- These characters are unsupported, even inside a token: U+0000–U+001F except tab, LF, vertical
  tab, form feed and CR; U+007F–U+00A0; U+1680; U+2000–U+200A; U+2028; U+2029; U+202F; U+205F;
  U+3000.
- Every other non-ASCII character, a byte order mark included, is refused because symbols and
  keywords are ASCII only. The refusal names the first such character of the token.
- Inside one token, the first offending character decides: an unsupported character met before
  any other non-ASCII character is refused as unsupported, at that character; a non-ASCII
  character met first gives the ASCII-only refusal, at the start of the token.
- This check comes before any number, symbol, keyword, tag or `##` rule. It also applies to the
  character or token that follows `#` or `##`: `#é` is the ASCII-only refusal, located at `#`.
- `\`, `@` and `#:` are refused as notations whatever follows them, and `#` directly followed by
  an unsupported character is refused for that character.
- In messages, `U+XXXX` is upper-case hexadecimal, at least four digits, with no padding beyond
  four (`U+00E9`, `U+1F600`).

## Profiles

One reader has two profiles (SEXP-LANG-ADR-0001). Both accept comments and `#_`.

- **Code** reads forms: values in which every symbol and collection carries its location and
  metadata. Every map and set literal, empty ones included, also keeps its forms in source order;
  nothing else does.
- **Data** reads literal values, with the location of their forms, and no metadata or literal
  forms. It validates the whole source: an invalid last form refuses the file.

The reader returns top-level forms one at a time, or all at once. After the end of input, asking
for the next form keeps returning none. In the data profile, the first such request may already
refuse; only reading all forms guarantees that the whole input was validated.

A refused token yields nothing: the reader never returns part of a token.

## Notations

| Notation | Reads as | Code | Data |
|---|---|---|---|
| `nil` `true` `false` | themselves | yes | yes |
| integers, ratios, doubles | numbers | yes | yes |
| `"…"` | string | yes | yes |
| `:name` `:ns/name` | keyword | yes | yes |
| `name` `ns/name` | symbol | yes | yes (a symbol value) |
| `( … )` `[ … ]` | list, vector | yes | yes |
| `{ k v … }` `#{ … }` | map, set | yes | yes |
| `'x` | `(quote x)` | yes | refused |
| `` `x `` | `(syntax-quote x)` | yes | refused |
| `~x` | `(unquote x)` | yes | refused |
| `~@x` | `(unquote-splicing x)` | yes | refused |
| `^:k x` `^{…} x` | metadata | yes | refused |
| `#(…)` with `%` `%N` `%&` | `(fn-shorthand (…))` | yes | refused |

`quote` is a [special form](#special-forms). What the other four heads mean is not described yet.

A prefix (`'`, `` ` ``, `~`, `~@`, `^`, `#_`) may be separated from its form by whitespace and
comments.

## Symbols and keywords

- ASCII only. A name is made of letters, digits and `* + ! - _ ' ? < > = . & % $`.
- A name does not start with a digit or `'`, nor with `+`, `-` or `.` followed by a digit.
- `/` separates one optional namespace from the name. The rules on the first character apply to
  both parts: `a/1` is invalid.
- `/` alone is the division symbol, and `ns//` is the division symbol qualified by `ns`.
  Otherwise `a/b/c`, `/a` and `a/` are invalid.
- Host interop is refused: in either part, a leading or trailing `.`, or `..`. So are `.` and
  `..` alone. `a.b` and `a.b/c.d` are valid.
- `'` may appear inside or at the end of a name (`a'b`, `a'`).
- `#` is allowed only as the last character of a symbol without namespace (`x#`); `a#b`, `a##`
  and `ns/x#` are invalid. The reader accepts `x#` anywhere, in both profiles. It is meant for
  syntax-quote; where it is valid in code is not a reader rule.
- `//` alone is an invalid symbol, and `+.x` is a valid one.
- A token is checked namespace first, then name; the first rule broken gives the message, so
  `.a/1` is the interop refusal.
  Inside one part, the character and first-character rules come before the interop rule: `a/1.`
  is a plain invalid symbol.
- A keyword is `:` followed by what would be a valid symbol, without `#`. `:nil`, `:true` and
  `:false` are valid keywords; `:/`, `:ns//` and `:1` are invalid.
- An invalid keyword is always reported as `invalid keyword: …`, with the token as written, colon
  included, even where a symbol would get the interop message.
- `nil`, `true` and `false` are those values only as whole tokens: `nil/x` and `true.x` are
  symbols.
- Outside `#(…)`, a symbol that starts with `%` is an ordinary symbol.

## Strings

- Any UTF-8 text between `"`, possibly over several lines.
- Escapes: `\"` `\\` `\n` `\t` `\r` and `\uXXXX` (exactly four hex digits naming a Unicode scalar
  value; surrogates are refused). Any other escape is refused.
- Raw U+0000–U+001F other than LF, tab and CR, and raw U+007F, are refused. U+0080–U+009F are
  accepted raw.
- An unknown escape is reported with the one character after the backslash as written, whatever
  it is.
- A bad `\u`, fewer than four hexadecimal digits before the end of input included, is refused as
  such, not as an unclosed string.
- Any other backslash followed by the end of input is an unclosed string.

## Collections

- A map literal needs an even number of forms.
- Two key forms of a map, or two items of a set, that are equal as data are refused. Keys that
  only become equal after evaluation are not the reader's to refuse.
- A map is checked in this order: unclosed, then odd count, then, in source order, the first key
  that is not orderable or duplicates an earlier one. A set is checked likewise, without the
  count.
- A duplicate message prints the second occurrence in canonical form: `#{2 4/2}` gives
  `duplicate item in a set literal: 2`, and `{[1 2] :a (1 2) :b}` gives
  `duplicate key in a map literal: (1 2)`.
- Keys and items stored in a map or set keep their location, metadata and literal forms.

## Metadata

- After `^` comes a keyword or a map literal. `^:k` means `{:k true}`; `^{…}` gives the map.
- A symbol or a string after `^` is a type hint (`^Type`, `^"…"`), which is refused. Anything
  else is invalid metadata.
- The target is a symbol, list, vector, map or set.
- Stacked metadata merges; a key given twice is refused.
- Whitespace, comments and discarded forms between two `^` do not break a stack.
- `^{}` adds nothing: a form whose metadata is empty has no metadata.
- Metadata applies to the form that follows it, prefix expansions included: `^:a 'x` annotates
  the list `(quote x)`, and `^:a #(…)` the `(fn-shorthand …)` list.
- Metadata is read left to right, then its target. A refusal inside a metadata form comes first.
- `^` where the keyword or map should be (`^^`) is invalid metadata.
- A duplicate key is refused when its second occurrence is read, before the target is looked at.
  A type hint or invalid metadata is refused without looking for a target.
- When the target takes no metadata, the refusal is located at the first `^` of the stack; `^{}`
  does not exempt the target.
- The reader keeps the keys and values of a metadata map as forms, as read, without evaluating
  them.
- A form with metadata is located at its first `^`; the target itself keeps its own location.

## Function shorthand

- `%` and `%1` are the first argument, `%N` the Nth (1 ≤ N ≤ 20), `%&` the rest.
- Inside `#(…)`, at any depth, an unqualified symbol that starts with `%` must be `%`, `%&` or
  `%N` with N from 1 to 20 without a leading zero. A qualified one, such as `a/%1` or `%/y`, is
  an ordinary symbol.
- Nested `#(…)` is refused.
- The wrapping `(fn-shorthand …)` list and its head symbol are located at `#`; the body list at
  its `(`.
- The lowering to a function is not described yet.

## Dispatch

- `#{`, `#(`, `#_` and `##` are the supported dispatch notations. The other known ones are
  refused by name (see [Refusals](#refusals)).
- `#` followed by an ASCII letter starts a tagged literal; the refusal names the tag token.
- Any other unknown dispatch is `unsupported reader notation #C`, where `C` is the single
  character that follows, or `unsupported reader notation #` at the end of input or before
  whitespace.
- `#:` is always `namespaced map literals are not supported`, whatever follows.
- `##` followed by a token other than `Inf`, `-Inf` or `NaN` is
  `unsupported symbolic value ##TOKEN`; with no token, `unsupported symbolic value ##`.

## Numbers

Exact integers of any size, exact reduced ratios and IEEE doubles; mixing exact and double gives
a double (SEXP-LANG-ADR-0001).

### Literals

| Kind | Form |
|---|---|
| Integer | `[+-]?` then `0` or digits without a leading zero; any size |
| Ratio | integer `/` unsigned integer; reduced (`4/2` reads as `2`, `2/4` as `1/2`) |
| Double | `[+-]? digits . digits ( [eE] [+-]? digits )?` or `[+-]? digits [eE] [+-]? digits` |
| Symbolic | `##Inf`, `##-Inf`, `##NaN`, in both profiles |

- A double is the nearest double, ties to even. A literal whose nearest double is infinite is
  refused; one that rounds to zero or a subnormal is accepted.
- `-0` and `+0` are the integer 0; `-0.0` and `-0e0` are the negative zero double.
- A token is a number attempt when it starts with a digit, with `+`, `-` or `.` followed by a
  digit, or with `+` or `-` followed by `.` and a digit. An invalid attempt is refused; it is
  never a symbol.
- A leading zero is refused in an integer, in the integer part of a double (`01.5`, `00.5`) and
  in either part of a ratio (`01/2`, `1/02`). `0`, `-0`, `0.5` and `0e0` are valid. Zeros may
  lead an exponent (`1e05`) and a fraction.
- A ratio's denominator is unsigned and not zero: `1/-2`, `1/` and `1/2/3` are invalid numbers.
- Hexadecimal, radix, the suffixes `N` and `M`, `1.` and `.5` are refused.
- In messages, the number text is the token as written, sign included.

### Refusal precedence

The optional sign of a number attempt is set aside, then the first condition that holds gives the
refusal:

1. hexadecimal: the attempt starts with `0x` or `0X`;
2. radix: one or more digits, then `r` or `R`;
3. suffix: it ends with `N` or `M` and is a valid literal without it;
4. decimal point: it contains a `.` without a digit on both sides (`1.`, `.5`, `1.x`, `1..2`,
   `1.e5`);
5. leading zero: it starts with `0` followed by a digit, or contains `/0` followed by a digit
   (`007`, `007N`, `01.5`, `007abc`, `01/2`, `1/02`, `1/00`);
6. zero denominator: a valid integer, `/`, then `0`;
7. generic `invalid number: …` (`1.5.2`, `1/-2`, `1/`, `12abc`, `1e`, `0b101`).

### Conversion, comparison and division

- Exact to double: the nearest double, ties to even; beyond the finite range, the infinity of the
  same sign (IEEE rounding). Double to exact is exact and defined for finite doubles only.
- `==` (numbers only) compares mathematical values: `(== 1 1.0)` is true,
  `(== 9007199254740993 9007199254740992.0)` is false, `(== 0.0 -0.0)` is true, and `NaN` is
  equal to nothing.
- `<` `<=` `>` `>=` compare mathematical values; any comparison with `NaN` is false.
- Dividing an exact by an exact zero is an error. With a double operand, division follows IEEE.

## Values

- Data values are `nil`, booleans, numbers, strings, keywords, symbols, lists, vectors, maps and
  sets.
- Functions and error values are values too, but not data. Neither is ever orderable.
- Collections are persistent, and maps and sets iterate in canonical order whatever the order of
  construction.
- A name is made of an optional namespace and a name. Only the names the reader accepts are
  values: a `/` in the name part other than the division symbol, or an empty namespace, is
  outside the value type.
- Equality, comparison, the orderability check and printing count one level of nesting depth per
  collection they enter, an empty one included, and fail on the depth limit beyond the maximum.
  Printing enters every collection; equality and the ordering part of comparison enter what they
  need to decide.
- The orderability check, alone or within comparison, need not enter map keys and set items,
  which are orderable by construction: through those, a result and a depth failure are both
  correct. Likewise, adding to a map or set may or may not count the depth of the key or item.

## Equality

- `=` is structural. Metadata, locations and literal forms never take part in `=` or in the
  order.
- An exact number is never `=` to a double: `(= 1 1.0)` is false.
- `=` on doubles is value identity: `(= 0.0 -0.0)` is false, so `-0.0` and `0.0` are two map
  keys.
- A list and a vector with equal items in the same order are `=`, so they are one map key. They
  still print differently.
- `NaN` equals nothing, itself included. A function equals only itself, and so does an error
  value: two errors built separately are not `=`, even with equal fields.

## Canonical order

A value is orderable when it contains, at any depth, no function, capability, `NaN` or opaque
value without a host order (SEXP-LANG-ADR-0001), and no error value. A `NaN` inside metadata or
literal forms does not count.

Comparing or sorting a value that is not orderable, or using it as a map key or set item, is an
error that names the offending value. This includes looking up or removing such a key or item.

Values are ordered by rank, then inside their rank:

| Rank | Values | Inside the rank |
|---|---|---|
| 1 | `nil` | |
| 2 | booleans | `false` < `true` |
| 3 | numbers | mathematical value, exact and doubles together; on a tie the exact comes first, and `-0.0` before `0.0` |
| 4 | strings | UTF-8 bytes (which is code point order) |
| 5 | keywords | without namespace first; then namespace bytes; then name bytes |
| 6 | symbols | as keywords |
| 7 | lists and vectors | item by item; a strict prefix comes first |
| 8 | maps | entry by entry in canonical order, key then value; a strict prefix comes first |
| 9 | sets | item by item in canonical order; a strict prefix comes first |
| 10 | opaque host values with an order | type name bytes, then the host's order |

For orderable values, comparison returns 0 exactly when `=` is true.

## Canonical printing of data

- One line per top-level value, ended by LF. Items are separated by one space, with no comma.
- `(a b)`, `[a b]`, `{k v k v}` and `#{a b}`; maps and sets in canonical order.
- Equal numbers print the same bytes.
- Integers in decimal; ratios as `N/D`, reduced, with `D > 1`.
- Doubles: the shortest digits, meaning the fewest decimal digits that read back to the same
  double; among those, the nearest to it; on a tie, the one whose last digit is even. With `e`
  the decimal exponent of the first digit:
  - when `-7 ≤ e ≤ 20`, positional notation, always with a fractional part (`1.0`, `0.001`,
    `123456789.0`);
  - otherwise `D.DDDe±N` with at least one fractional digit, no `+` and no leading zero in the
    exponent (`1.0e21`, `1.5e-8`).
- `-0.0`, `##Inf`, `##-Inf` and `##NaN` print as such.
- Strings between `"`, with `\"` `\\` `\n` `\t` `\r`, and `\u00xx`, with lower-case
  hexadecimal digits, for the other control characters (U+0000–U+001F, U+007F); everything else
  as UTF-8.
- Reading a printed data value with the data profile gives an `=` value (a value that holds
  `##NaN` equals nothing), and printing it again gives the same bytes.
- Values that are not data print in a form the reader refuses. A function prints as `#<fn NAME>`,
  or `#<fn>` without a name. An error value prints as `#<error CATEGORY: MESSAGE>`, the category
  written as a keyword without its colon and the message as is.

## Analysis and evaluation

- One top-level form at a time is read, analyzed (expanded, resolved and checked) and evaluated
  before the next is read (SEXP-LANG-ADR-0001). A top-level `(do a b …)` is a sequence of
  top-level forms.
- Analysis checks the whole form before any of it runs: after an analysis error nothing of the
  form has been evaluated, and no `try` inside the form can catch it.
- Forms belong to one unnamed namespace. A host supplies the names it refers.
- A symbol resolves to a local binding, else to a definition of the namespace or a referred name.
  Anything else is an analysis error.
- Evaluation is strict, left to right, in source order. A vector, map or set literal evaluates its
  forms in source order (a map: key, value, key, value, …), then builds the value. Two keys or
  items that are equal after evaluation are a `:duplicate-key` error; one that is not orderable is
  a `:not-orderable` error.
- `nil` and `false` are false; every other value is true (SEXP-LANG-ADR-0001).
- `nil`, booleans, numbers, strings and keywords evaluate to themselves, and so does the empty
  list `()`.
- Left unspecified: the exact unit of depth; the meaning of `ns` at the head of a list; what the
  definitions hold for a `def` whose form was refused or whose init raised, beyond the name having
  no value.

### Reserved names and bindings

- The special form names are reserved: `quote` `if` `do` `def` `let*` `fn*` `loop*` `recur`
  `throw` `try` `catch` `finally`, and `ns`. They cannot be defined, bound as locals, parameters
  or `catch` names, or shadowed.
- A special form name used anywhere but at the head of a list is refused.
- `syntax-quote`, `unquote`, `unquote-splicing` and `fn-shorthand` are not special forms: at the
  head of a list they are unresolved symbols.
- A symbol that ends in `#` is refused where it is resolved or bound: a reference, a binding name,
  a parameter or a `def` name. Under `quote` it is data.
- A local may shadow a definition or a referred name. A parameter or local may take the name of
  the enclosing function, which it then shadows.
- A host refers a name with `Sexp_eval.refer`. It accepts any valid symbol name without
  namespace, `/` included, and raises `Invalid_argument` for a special form name, a name ending
  in `#`, or a name already referred or defined.

## Special forms

| Form | Meaning |
|---|---|
| `(quote x)` | `x` as data, unevaluated |
| `(if test then)` `(if test then else)` | without `else`, a false test gives `nil` |
| `(do form…)` | evaluates in order, value of the last; `(do)` is `nil` |
| `(def name)` `(def name init)` | defines `name` in the namespace; without `init` only declares it |
| `(let* [name init …] body…)` | sequential local bindings |
| `(fn* name? [param…] body…)` `(fn* name? ([param…] body…)…)` | a closure with one or more arities |
| `(loop* [name init …] body…)` | as `let*`, and a target for `recur` |
| `(recur arg…)` | rebinds the nearest `loop*` or function arity and jumps to it |
| `(throw error)` | raises an error value |
| `(try body… (catch …)… (finally body…)?)` | see [`try`](#try-catch-and-finally) |

- The body of `let*`, `loop*` and each function arity is an implicit `do`. An empty body gives
  `nil`.
- `let*`, `fn*` and `loop*` bind plain symbols only: symbols without namespace. There is no
  destructuring in these forms.
- `let*` and `loop*` may bind one name twice: the later binding shadows the earlier one.

### `fn*`

- Parameters are symbols without namespace. `& rest`, last, makes the arity variadic; `rest` is a
  list, or `nil` when empty.
- A function has at most one variadic arity. Fixed arities have distinct counts, and the variadic
  arity takes at least as many fixed parameters as any other arity.
- The optional `name` is bound inside the function to the function itself.

### `def`

- `def` is allowed at top level only, directly or inside a top-level `do`. It returns `nil`.
- A name is defined once per namespace. Defining a defined or referred name is refused.
- `(def name)` declares a name whose definition comes later in the same namespace. Declaring a
  name that is already declared, defined or referred is refused. A declared name is defined at
  most once.
- The name exists from the analysis of its `def`, so its init may refer to it (recursion).
  Reading its value before the definition completes is an `:undefined` error.
- When the init raises, the name stays undefined and the evaluation has failed.
- Metadata on the name (`^:private`, `^{:doc "…"}`, …) is kept on the definition. Its values are
  evaluated, before the init, in the canonical order of their keys. They may mention the name
  being defined; reading it there is an `:undefined` error.
- A name has one definition entry, at the position of its first `def` (the declaration when there
  is one). The entry's location (`defined_at`) and metadata are those of the `def` that currently
  describes it: the declaration while the name is only declared, then the definition. The
  location is that of the name symbol.
- `def` does not name a function: `(def f (fn* [] …))` is an anonymous function, `fn` in messages
  and traces.

### `recur`

- `recur` must be in tail position of its target, with exactly as many arguments as the target
  binds. For a variadic arity, the rest parameter is one argument.
- `recur` cannot cross a `try`: inside the body, a `catch` or the `finally` of a `try`, its target
  cannot be outside that `try`. A `loop*` or `fn*` inside the `try` is a valid target.

## Calls

- A call evaluates its head, then its arguments, then checks that the head is a function and has
  an arity for the count. `:not-callable` and `:arity` errors are therefore raised after the
  arguments ran.
- Only functions, closures and natives, are callable. Calling a keyword, a map, a set, a vector
  or any other value is a `:not-callable` error.
- A count no arity accepts is an `:arity` error naming the function and the count. When a fixed
  arity and the variadic arity both accept a count, the fixed one is called.
- A call in tail position of a function body is a tail call: it consumes no nesting depth,
  whatever it calls. `recur` is the explicit, checked form of it.
- A call that a native makes back into language code (`Sexp_eval.apply`) is not a tail call: it
  counts one level of depth.

## Errors

An error value carries:

- a message (a string);
- data (a map);
- a category (a keyword);
- the location where it was raised;
- the trace: the chain of calls and expansions that led there;
- optionally, a cause (another error value).

An error value is immutable. It is equal only to itself, is not orderable and prints as
`#<error CATEGORY: MESSAGE>`.

`ex-info`, `ex-message`, `ex-data`, `ex-cause`, `ex-category` and `ex-location` are kernel natives,
described with the kernel (not yet).

### Categories

| Category | Raised when |
|---|---|
| `:type` | an argument has the wrong kind |
| `:arity` | a function is called with a count it has no arity for |
| `:not-callable` | the head of a call is not callable |
| `:arithmetic` | an exact number is divided by zero |
| `:not-orderable` | a non-orderable value is compared, sorted, or used as a key or item |
| `:duplicate-key` | a map or set literal has two equal keys or items after evaluation |
| `:out-of-bounds` | an index is outside a vector, list or string |
| `:undefined` | a declared name is used before its definition |
| `:capability` | a revoked capability is used |
| `:user` | the error is built by `ex-info` |

A host native may raise its own categories, namespaced by the host (`:build/…`).

### `throw`

- `throw` accepts an error value only; anything else is a `:type` error.
- Throwing an error that has no location raises a copy that carries the location of the `throw`
  and the trace at that point. The copy is a different value: it is not `=` to the original.
- An error that already has a location is raised as is. A caught error thrown again is the same
  value, with the same location and trace.

### `try`, `catch` and `finally`

`(try body… (catch CATEGORY name body…)… (finally body…)?)`

- The body forms come first, then the `catch` clauses, then at most one `finally`, last.
- `CATEGORY` is a keyword, with or without namespace. `(catch :category name body…)` catches the
  errors of that category; `(catch :default name body…)` catches every ordinary error.
- Clauses are tried in order. The first that matches runs with `name` bound to the error value.
  Two clauses for one category are refused.
- `finally` runs after the body and any clause, whether they returned or raised; its value is
  discarded.
- An error raised in a `catch` or `finally` replaces the one in flight.
- `(try)` is valid and gives `nil`, as does an empty `catch` or `finally` body.
- `try` catches ordinary errors only: never an analysis error of its own form, a
  [limit failure](#limits) or a [cancellation](#cancellation).
- An error that no `try` catches ends the evaluation; the host receives the error value.

### Locations and traces

- An error that a native raises without a location is located at the nearest call form in
  language code that is in progress, even when another native called that native.
- An error raised by a function that the host calls directly through `Sexp_eval.apply` has no
  location unless the function gives one.
- The trace lists the calls in progress when the error was raised, innermost first: one `Call`
  frame for each function entered and not yet returned, natives included. An error raised by a
  native therefore has that native's frame first.
- A frame is labelled with the function's name, `fn` without one. Its site is the call form; it
  is absent for a call made by a native through `Sexp_eval.apply`.
- A tail call replaces the frame of its caller. A call that fails before entering its function
  (`:not-callable`, `:arity`) adds no frame and, in tail position, has not replaced its caller's
  frame.

### Failures of natives

- A native's comparison of a non-orderable value becomes a `:not-orderable` error, and its
  division by zero an `:arithmetic` error, both located at the call. Ordinary errors, limit
  failures and cancellation raised through a native pass unchanged.
- Any other exception is a defect of the native. It ends the evaluation at once, like a limit: no
  `catch` sees it, no `finally` runs, and it reaches the host unchanged.

## Limits

- Every read and every evaluation is given explicit limits by its host: time (against a clock the
  host supplies), memory and nesting depth. None has a default; a missing limit is an error before
  reading.
- Exceeding one is a limit failure, never a syntax error, and reports no value.
- A limit failure is not a refusal. It has a kind (time, memory, depth, or grace for an expired
  [grace period](#cancellation)), no location and no message.
- The reader counts one level of depth per collection and per prefix (`'`, `` ` ``, `~`, `~@`,
  `^`, `#_`, `#(`). A form nested N levels deep needs a maximum depth of at least N.
- Each prefix counts one level for the form it applies to, stacked ones included: `^:a ^:b x`
  and `''x` put `x` two levels deep, and `#_ #_ a b` reads the second `#_` one level inside the
  first.
- A limit failure wins over a syntax error found deeper than the limit.

### Evaluation depth

- Depth counts the evaluations in progress. Evaluating an argument, the head of a call, a
  binding's init, a test, an item of a collection literal, a `try` body, clause or `finally`, or a
  body form that is not the last adds one level while it runs.
- A form in tail position (the last form of a function body, of `do`, `let*` or `loop*`, and the
  branches of an `if` in tail position) adds none, and a tail call replaces its caller.
- Analysis also counts one level per nested form.
- Unbounded recursion that is not made of tail calls ends as a depth limit failure. Depth never
  crashes the host, for any maximum depth up to 10,000.

### Limit failures during evaluation

A limit failure (time, memory, depth or grace) ends the evaluation at once: no `catch` sees it
and no `finally` runs (SEXP-LANG-ADR-0001). The host receives the kind of the limit, never another
result.

## Cancellation

- The host may ask for the cancellation of an evaluation at any time, with a grace period
  (`Sexp_budget.cancel ~grace_ms`). The first request wins.
- The evaluation notices the request at its next step. The code in which it is noticed stops
  there, a `finally` body included. From then on no `catch` matches the cancellation; every
  enclosing `finally` runs, innermost first, and the evaluation ends as cancelled.
- Only the cancellation itself is uncatchable. An ordinary error raised inside a `finally` that
  runs during a cancellation is caught normally by a `try` inside that `finally`. If it escapes
  the `finally`, it is discarded: the remaining `finally` blocks still run.
- The grace period starts when the evaluation notices the request. When it expires, the
  evaluation ends at once as a limit failure of kind grace.
- The time limit keeps running during the grace period; the earlier of the two ends the
  evaluation.
- A request that no check notices before the evaluation ends changes nothing: the evaluation ends
  with its value or error.

## Outcome of an evaluation

An evaluation ends with exactly one of:

- a value: that of the last top-level form, `nil` when there is none;
- an uncaught error value;
- cancelled;
- a limit failure, with its kind;
- a reader refusal or an analysis error, both located.

Definitions made by earlier top-level forms stay visible to the host for diagnostics, but the host
must treat a failed evaluation as failed. A [defect of a native](#failures-of-natives) is not one
of these outcomes: its exception reaches the host.

## Refusals

### Reader refusals

Message texts are the contract. Every refusal is located. `…` is replaced
by the offending text, except in `nested #( … ) is not supported`, which is literal. When several
forms are unclosed, the innermost one is reported.

Unless a rule says otherwise, a refusal is located at the first character of the offending token
or notation.

| Case | Message | Located at |
|---|---|---|
| invalid UTF-8 | `the source is not valid UTF-8` | the first invalid byte |
| other whitespace or control character | `unsupported character U+XXXX outside a string or comment` | that character |
| non-ASCII in a symbol or keyword | `symbols and keywords are ASCII only: U+XXXX` | the start of the token (after `#` or `##`: the `#`) |
| end of input inside a form | `unexpected end of input: unclosed ( opened here` (resp. `[`, `{`, `#{`, `"`) | the opening of the innermost unclosed form (string: its opening quote; `#(…)`: its `(`) |
| closing delimiter without opener, or right after a prefix | `unexpected )` (resp. `]`, `}`) | that closing delimiter |
| mismatched delimiter | `expected ) to close ( but found ]` (and the other pairs) | the closing delimiter found |
| prefix without a form (`'`, `` ` ``, `~`, `~@`, `^`, `#_`) | `unexpected end of input after '` (resp. the prefix) | the innermost prefix (`''`: the second `'`) |
| odd map | `a map literal needs an even number of forms` | the map's `{` |
| duplicate key | `duplicate key in a map literal: …` | the start of the second key form |
| duplicate item | `duplicate item in a set literal: …` | the start of the second item form |
| unknown string escape | `unsupported string escape \…` | the backslash |
| bad `\u` | `\u needs four hexadecimal digits naming a Unicode scalar value` | the backslash |
| raw control character in a string | `unescaped control character U+XXXX in a string` | that character |
| token that starts like a number but is not one | `invalid number: …` | the start of the token |
| leading zero | `invalid number: …: leading zeros and octal notation are not supported` | the start of the token |
| hexadecimal | `invalid number: …: hexadecimal notation is not supported` | the start of the token |
| radix | `invalid number: …: radix notation is not supported` | the start of the token |
| `N` or `M` suffix | `invalid number: …: integers are always exact and of any size; the N and M suffixes are not supported` | the start of the token |
| `1.` or `.5` | `invalid number: …: a decimal point needs digits on both sides` | the start of the token |
| zero denominator | `invalid number: …: a ratio cannot have a zero denominator` | the start of the token |
| double out of range | `invalid number: …: out of the range of doubles; write ##Inf or ##-Inf` | the start of the token |
| `##` other than the three | `unsupported symbolic value ##…` | the `#` |
| invalid symbol or keyword | `invalid symbol: …` / `invalid keyword: …` | the start of the token |
| interop dots | `invalid symbol: …: host interop is not supported` | the start of the token |
| `::name` | `auto-resolved keywords (::) are not supported` | the first `:` |
| `\c` | `character literals are not supported` | the `\` |
| `@x` | `deref (@) is not supported: there are no mutable references` | the `@` |
| `#"…"` | `regular expressions are not supported` | the `#` |
| `#'x` | `var quote (#') is not supported` | the `#` |
| `#?` `#?@` | `reader conditionals are not supported` | the `#` |
| `#:ns{…}` | `namespaced map literals are not supported` | the `#` |
| `#=` | `read-time evaluation (#=) is not supported` | the `#` |
| `#tag form` | `tagged literals are not supported: #…` | the `#` |
| `#!` | `#! comments are not supported` | the `#` |
| `#<` and any other `#` dispatch | `unsupported reader notation #…` | the `#` |
| type hint | `type hints are not supported; metadata is ^:keyword or ^{map}` | the `^` concerned |
| metadata other than a keyword, map or type hint | `invalid metadata: metadata is ^:keyword or ^{map}` | the `^` concerned |
| metadata on a non-symbol, non-collection | `metadata applies to a symbol or a collection` | the first `^` of the stack |
| metadata key twice | `duplicate metadata key: …` | the `^` that introduces the second occurrence |
| nested `#(…)` | `nested #( … ) is not supported` | the `#` of the nested `#(` |
| `%0`, `%21`, … | `invalid function shorthand argument: …` | the `%…` symbol |
| code notation in the data profile | `not a data value: quote` (resp. `syntax-quote`, `unquote`, `unquote-splicing`, `metadata`, `function shorthand`) | the prefix, before looking at what follows, end of input included |
| `NaN` as key or item | `not orderable: ##NaN cannot be a map key or set item` | the start of the key or item form, however deep the `##NaN` |

### Analysis refusals

Message texts are the contract. Every analysis refusal is located. `…`, `NAME`, `N`, `M`, `FORM`,
`REASON` and `CATEGORY` stand for the offending text or count (`N` and `M` in decimal); `...` is
literal.

- A refusal "at" a name, parameter or clause is located at that form when it carries a location
  (a symbol or a collection), and at the enclosing special form's list when it does not (a number,
  string, keyword, boolean or `nil`).
- A symbol with metadata is located at the symbol itself, and a collection with metadata at its
  own opening delimiter, not at the `^`.
- A special form checks its own shape (the number and kind of its direct parts, binding names,
  parameter lists and `recur` counts) before its parts are analyzed: `(if nope 1 2 3)` is the
  malformed `if`, `(let* [a nope b] 1)` the odd bindings, and a `recur` with a wrong count is
  refused for the count whatever its arguments contain.
- When a top-level form has several refusals, the first one met depth-first, left to right, is
  reported.

| Case | Message | Located at |
|---|---|---|
| unresolved symbol | `unresolved symbol: …` | the symbol |
| unresolved symbol naming a [deliberate difference](#deliberate-differences) | `… is not supported: REASON` | the symbol |
| special form name not at the head of a list | `… is a special form and cannot be used as a value` | the symbol |
| reserved name defined or bound | `… is a special form and cannot be defined or bound` | the symbol |
| symbol ending in `#` outside syntax-quote | `… is only valid inside syntax-quote` | the symbol |
| declared name declared again | `… is already declared in this namespace` | the name |
| other second definition or declaration | `… is already defined in this namespace` | the name |
| `def` not at top level | `def is only allowed at top level` | the `def` list |
| `recur` outside tail position | `recur must be in tail position` | the `recur` list |
| `recur` without a target | `recur has no enclosing loop* or function` | the `recur` list |
| `recur` with a wrong count | `recur takes N arguments here, not M` | the `recur` list |
| `recur` across `try` | `recur cannot cross try` | the `recur` list |
| `catch` not a clause of a `try` | `catch is only allowed inside try` | the `catch` list |
| `finally` not a clause of a `try` | `finally is only allowed inside try` | the `finally` list |
| shape of `quote` | `malformed quote: expected (quote form)` | the special form's list |
| shape of `if` | `malformed if: expected (if test then) or (if test then else)` | the special form's list |
| shape of `def` | `malformed def: expected (def name) or (def name init)` | the special form's list |
| `def` name | `malformed def: the name must be a symbol without namespace` | the name form |
| shape of `let*` | `malformed let*: expected (let* [name init ...] body...)` | the special form's list |
| shape of `loop*` | `malformed loop*: expected (loop* [name init ...] body...)` | the special form's list |
| odd `let*` bindings | `malformed let*: bindings need an even number of forms` | the vector |
| odd `loop*` bindings | `malformed loop*: bindings need an even number of forms` | the vector |
| `let*` binding name | `malformed let*: a binding name must be a symbol without namespace` | the name form |
| `loop*` binding name | `malformed loop*: a binding name must be a symbol without namespace` | the name form |
| shape of `fn*` | `malformed fn*: expected (fn* name? [param...] body...) or (fn* name? ([param...] body...)...)` | the special form's list |
| parameter | `malformed fn*: a parameter must be a symbol without namespace` | the parameter |
| misplaced `&` | `malformed fn*: & must be followed by exactly one parameter, the last` | the `&` |
| duplicate parameter | `malformed fn*: duplicate parameter NAME` | the second occurrence |
| two variadic arities | `malformed fn*: more than one variadic arity` | the second variadic arity |
| two arities of one count | `malformed fn*: two arities take N parameters` | the second such arity |
| fixed arity over the variadic one | `malformed fn*: a fixed arity takes more parameters than the variadic arity` | that fixed arity |
| shape of `throw` | `malformed throw: expected (throw error)` | the special form's list |
| order of the parts of `try` | `malformed try: catch and finally clauses come last, and finally once, at the end` | the first form that breaks the order |
| shape of a `catch` clause | `malformed try: expected (catch :category name body...)` | the clause |
| two clauses for one category | `malformed try: two catch clauses for :CATEGORY` | the second clause |

A `catch` clause is malformed when its category is not a keyword or its name is missing or is not
a symbol without namespace. A special form name as that name is the reserved-name refusal.

Host interop such as `(.method x)`, `(Class/static x)` or `(Class. x)` gets a reader refusal or
`unresolved symbol: …`. `()` in code is not an empty call: it evaluates to itself.

### Deliberate differences

When one of these symbols is otherwise unresolved, the refusal names the difference
(SEXP-LANG-ADR-0001). A library that defines one of these names takes it out of the table.

| Symbols | Reason |
|---|---|
| `atom` `swap!` `reset!` `deref` `ref` `agent` `volatile!` `alter-var-root` `set!` `add-watch` | `there are no mutable references` |
| `binding` `with-redefs` `with-local-vars` `var` `var-get` `intern` | `there are no dynamic variables` |
| `eval` `load` `load-file` `load-string` `read-string` `resolve` `ns-resolve` `require` `use` `refer` `in-ns` `import` | `code is loaded only by the ns form` |
| `lazy-seq` `lazy-cat` `delay` `force` `iterate` `repeat` `cycle` `repeatedly` `line-seq` | `evaluation is strict: there are no lazy or infinite sequences` |
| `defprotocol` `defmulti` `defmethod` `extend-type` `extend-protocol` `deftype` `defrecord` `reify` `proxy` | `there is no extension registry shared between modules` |
| `new` `doto` `memfn` `bean` | `there is no host interop` |
| `println` `print` `prn` `pr` `printf` `slurp` `spit` `read-line` `flush` `newline` | `evaluation has no input or output` |
| `rand` `rand-int` `rand-nth` `shuffle` `random-uuid` | `evaluation is deterministic` |
| `future` `promise` `pmap` `pcalls` `locking` `time` `System/currentTimeMillis` `Thread/sleep` | `evaluation has no clock, thread or process` |
| `unchecked-add` `unchecked-multiply` `bigint` `bigdec` `long` `int` `short` `byte` | `integers are exact and of any size` |

### Errors the core raises

These are ordinary errors, raised during evaluation. `TYPE` is one of `nil`, `boolean`, `number`,
`string`, `keyword`, `symbol`, `list`, `vector`, `map`, `set`, `function`, `error`. `NAME` is the
function's name, or `fn` when it has none. `N` is a decimal count. `…` is the value, printed: for
a duplicate, the second one; for a value that is not orderable, the innermost offending one (the
`##NaN`, function or error itself).

| Category | Message | Located at |
|---|---|---|
| `:arity` | `wrong number of arguments (N) passed to NAME` | the call |
| `:not-callable` | `cannot call a TYPE` | the call |
| `:type` | `throw expects an error, not a TYPE` | the `throw` |
| `:undefined` | `NAME is declared but not defined yet` | the symbol |
| `:duplicate-key` | `duplicate key in a map: …` | the literal |
| `:duplicate-key` | `duplicate item in a set: …` | the literal |
| `:not-orderable` | `not orderable: … cannot be a map key or set item` | the literal |
| `:not-orderable` | `not orderable: …` (raised inside a native) | the call |
| `:arithmetic` | `division by zero` (raised inside a native) | the call |
