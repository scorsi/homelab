# Language reference

This covers source text, notations, numbers, values, equality and canonical order, canonical
printing, analysis and evaluation, special forms, macros, syntax-quote, generated symbols, the
function shorthand, expansions, modules and the `ns` form, loading, native interfaces, host
values and capabilities, calls, errors, limits and cancellation, and the refusals. The kernel's
natives are described in the [kernel reference](kernel.md), the library written in the language in
the [standard library reference](library.md), and the OCaml side in the
[host interface guide](host-interface.md). The
[differences from Clojure](differences-from-clojure.md) are listed in one place.

The language is the one of SEXP-LANG-ADR-0001 and SEXP-LANG-ADR-0002; this reference specifies
details within them.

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

These five heads are [special forms](#special-forms).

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
  [syntax-quote](#syntax-quote); where it is valid in code is not a reader rule.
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
- What `fn-shorthand` evaluates to is described in
  [Function shorthand evaluation](#function-shorthand-evaluation).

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
- Functions, error values and [opaque host values](#host-values), capabilities included, are
  values too, but not data. Functions and error values are never orderable.
- Collections are persistent, and maps and sets iterate in canonical order whatever the order of
  construction.
- A name is made of an optional namespace and a name. Only the names the reader accepts and the
  names of [generated symbols](#generated-symbols) are values: a `/` in the name part other than
  the division symbol, or an empty namespace, is outside the value type.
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
- Two opaque values of one type are `=` when the host's equality says so; any other pair with an
  opaque value is not. A capability is equal only to itself.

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

For orderable values, comparison returns 0 exactly when `=` is true. Ordered opaque types have
distinct names: comparing two values of different ordered types with one name raises
`Invalid_argument`.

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
  `##NaN` equals nothing), and printing it again gives the same bytes. A value that holds a
  [generated symbol](#generated-symbols) is the exception: the reader refuses its name.
- Values that are not data print in a form the reader refuses. A function prints as `#<fn NAME>`,
  or `#<fn>` without a name. An error value prints as `#<error CATEGORY: MESSAGE>`, the category
  written as a keyword without its colon and the message as is. An opaque value prints as
  `#<TYPE TEXT>`, TYPE being its type name and TEXT what `Sexp_value.Opaque.text` gives, or as
  `#<TYPE>` when the text is empty. A capability prints as `#<capability NAME>`.

## Analysis and evaluation

- One top-level form at a time is read, analyzed (expanded, resolved and checked) and evaluated
  before the next is read (SEXP-LANG-ADR-0001). A top-level `(do a b …)` is a sequence of
  top-level forms.
- A top-level form is expanded until it is not a macro call. If the result is a `do`, its
  subforms are top-level forms in turn, so a macro may produce several definitions.
- Analysis checks the whole form before any of it is evaluated: after an analysis error nothing of
  the form has been evaluated, and no `try` inside the form can catch it. The macro calls that
  analysis met before the error have been expanded, so the functions of those macros have run.
- An evaluation has a root namespace, made by the host, and the [modules](#modules-and-the-ns-form)
  it loads. [Resolution of symbols](#resolution-of-symbols) says what a symbol names.
- A symbol that does not resolve is an analysis error.
- Evaluation is strict, left to right, in source order. A vector, map or set literal evaluates its
  forms in source order (a map: key, value, key, value, …), then builds the value. Two keys or
  items that are equal after evaluation are a `:duplicate-key` error; one that is not orderable is
  a `:not-orderable` error.
- `nil` and `false` are false; every other value is true (SEXP-LANG-ADR-0001).
- `nil`, booleans, numbers, strings and keywords evaluate to themselves, and so does the empty
  list `()`.
- Left unspecified: the exact unit of depth; what the definitions hold for a `def` whose form was
  refused or whose init raised, beyond the name having no value; which limit (depth or time) ends
  an endless expansion.

### Reserved names and bindings

- The special form names are reserved: `quote` `if` `do` `def` `let*` `fn*` `loop*` `recur`
  `throw` `try` `catch` `finally` `syntax-quote` `unquote` `unquote-splicing` `fn-shorthand`, and
  `ns`. They cannot be defined, bound as locals, parameters or `catch` names, or shadowed.
- A special form name used anywhere but at the head of a list is refused.
- A symbol that ends in `#` is refused where it is resolved or bound: a reference, a binding name,
  a parameter or a `def` name. Under `quote` it is data, and in a
  [syntax-quote](#syntax-quote) template it stands for a generated symbol.
- A local may shadow a definition or a referred name. A parameter or local may take the name of
  the enclosing function, which it then shadows.
- A host refers a name into the root namespace with `Sexp_eval.refer`, giving its home
  namespace. It accepts any valid
  symbol name without namespace, `/` included, and raises `Invalid_argument` for a special form
  name, a name ending in `#`, a name already referred or defined, or a home that is not a valid
  namespace name or is the evaluation's own.

## Modules and the `ns` form

A module is a source whose first form is a literal `ns` form (SEXP-LANG-ADR-0002). Nothing in it
is evaluated. `ns` anywhere else, the root namespace included, is refused.

```
(ns NAME DOCSTRING? ATTRIBUTES? CLAUSE*)
CLAUSE = (:require SPEC*)
SPEC   = [NAMESPACE :as ALIAS? :refer [NAME*]?]   options in any order, each once
```

- `NAME` is a symbol without namespace: the name for which the module was resolved.
- `DOCSTRING` is a string. `ATTRIBUTES` is a map of data values. A docstring is the attribute
  `:doc`, and a module does not give both. The core reads `:sexp-lang/core`, which is `true` or
  `false` when present, and gives the whole map to the host.
- A spec makes the namespace usable under its full name (`other.ns/x`), under `ALIAS`
  (`alias/x`) and each referred `NAME` unqualified. `[b]` alone is a valid spec; a bare symbol
  is not.
- The only clause is `:require`. `:refer :all` and other wildcards, unknown and repeated options,
  a namespace required twice, an alias used twice and a name referred twice (in one spec or
  across specs) are refused.
- In a qualified symbol, a prefix that is the full name of a namespace existing in the
  evaluation names that namespace, whatever the aliases. An alias equal to the full name of
  another known namespace is refused before evaluation; an alias equal to the name of the
  namespace that it stands for is accepted.
- `sexp-lang.kernel` and `sexp-lang.core` are referred implicitly and cannot be required.
- A referred name is a public definition of that namespace.
- Imports form an acyclic graph; a module that requires itself is a cyclic require.

The refusals are in [Load refusals](#load-refusals).

## Resolution of symbols

In a module, a symbol resolves in this order:

1. a local;
2. unqualified: a definition of the module; a name that it refers explicitly; a public name of
   `sexp-lang.core`, unless the module states `{:sexp-lang/core false}`; a public name of the
   kernel `sexp-lang.kernel`;
3. qualified `X/name`: `X` is the module's own name, else the full name of a namespace among
   those the module requires directly or through others, the kernel and `sexp-lang.core`
   included, so that the qualified names of an expansion resolve where it lands, else an alias
   of the module. A full name always wins: no alias can take it over.
   The name is a definition of that namespace, public unless it is the module's own.

A qualified symbol never resolves to a local.

### Privacy and referred names

- A definition is private when its name carries `:private true` as read (`^:private`), a literal
  like `:macro`. A `:private` value other than the literal `true` or `false` is refused, and a
  declaration and its definition agree on it.
- A private name is refused outside its namespace, however it is written, including in the
  expansion of a macro of that namespace: the helpers of macros are public.
- A module cannot define or declare a name that it refers, explicitly or implicitly (a public
  name of the kernel, or of `sexp-lang.core` unless it states `{:sexp-lang/core false}`). A local
  may shadow any of them.
- A module cannot refer explicitly a name that it also gets implicitly.

### Modules without `sexp-lang.core`

A module that states `{:sexp-lang/core false}` refers the kernel alone. It may only require
modules that state it too, directly or through others, so that no name of `sexp-lang.core` is
reachable from it.

### The root namespace

The host makes the root namespace (`Sexp_eval.create ~namespace`), to evaluate forms outside a
module. Its name is a symbol name without `/` or `#`. It has no `ns` form and no implicit name.
It uses:

- its own definitions;
- what the host refers into it, also under `HOME/name`;
- under their full names, the public names of every namespace loaded in the evaluation and of
  every native interface of the host, the kernel included.

A host cannot load or require a namespace with the root namespace's name.

## Loading

A host loads a namespace by name (`Sexp_eval.load`). Before anything is evaluated, the core
resolves the whole import graph: for each namespace, the resolver gives a source, the core reads
its first form, checks the `ns` form and goes on with its requires, `sexp-lang.core` included when
implicit. Every refusal found then is a [load refusal](#load-refusals), and nothing of any module
of that load has been evaluated. A reader refusal in the first form of a module is reported as
the reader refusal it is.

- Sources are first read depth-first: the requested module, then `sexp-lang.core` when the module
  implies it, then its specs in order, each with what it needs in the same way.
- Each namespace is then evaluated once, after everything it needs, one top-level form at a time.
  A namespace is shared by all that require it. Loading a loaded module does nothing.
- Whether a referred name exists, is public and is not also implicit is checked when the
  requiring module starts, after the modules it requires were evaluated. These are analysis
  refusals.
- A failed load ends the evaluation.
- A [generated symbol](#generated-symbols) is qualified by the namespace being evaluated, with
  that namespace's counter, whichever namespace defines the macro that generates it. Outside any
  load, that is the root namespace.

### Resolver

The host maps names to sources with a resolver; the core sees no file layout
(SEXP-LANG-ADR-0002).

- `find` gives for a name either a source, with the name of its bytes used in locations, the
  bytes and the host's own metadata about the module (its exports), or the reason why there is no
  such module.
- `visible` is asked for each require written in a module, after both `ns` forms are read, with
  each side's name, attributes and exports. It accepts or gives a reason. The core gives
  visibility no meaning of its own. It is not asked for the host's own request, the implicit
  require of `sexp-lang.core` or native namespaces.

### Provenance and definitions

- `Sexp_eval.sources` gives every source read, in the order of first reading, those of a refused
  load included.
- `Sexp_eval.definitions` and `Sexp_eval.definition` take a namespace name. A definition tells
  whether it is private and whether it is a macro.

## Native interfaces

A native interface is a namespace of natives that the host gives when it creates the evaluation:
its name and, for each native, its name, arities and implementation. It has no version
(SEXP-LANG-ADR-0002).

- The arities are fixed counts and at most one variadic minimum, and no two accept one count.
  The core checks the count of arguments against them: another count is refused or an `:arity`
  error ([calls](#calls)).
- Every native of an interface is public.
- A module requires a host's native namespace like any other: `[host.ns :as h :refer [f]]`.
- A provided native namespace wins: the resolver is not asked for its name, and loading it by
  name is refused.
- The [kernel](kernel.md) is the interface `sexp-lang.kernel`, referred implicitly. Every module
  needs it: a host that does not provide it cannot load a module.

## Host values

A host defines types of opaque values: a type name (`host.ns/type`), a printer for the text of
`#<TYPE TEXT>`, an equality and optionally an order. The payload type is extended by the host,
without casts.

- A value of a type with an order is orderable and ranks after sets, by type name, then by the
  host's order, which agrees with its equality. Without an order, it is not orderable.
- Opaque values are not code: one in an expansion is refused like a function.
- The reader never produces one, and `#<` is not readable.

## Capabilities

A capability is a value that only a host creates (`Sexp_eval.Capability.create ~name`) and that
it may revoke at any time (`revoke`) (SEXP-LANG-ADR-0002). It is equal only to itself, is not
orderable, prints as `#<capability NAME>` and is never produced by the reader or by language
code.

- A native that needs one checks it with `Capability.check`, which raises a `:capability` error
  once it is revoked, and a `:type` error for a value that is not a capability.
- A loaded module never holds one: a `def` whose value contains a capability is a `:capability`
  error. The check walks collections at any depth and the data of error values, their causes
  included; it does not see metadata or what a function closes over.
- The result of an expansion cannot contain one either.
- Language code obtains one only from the host: as the argument of a function that the host
  calls, as a name that it refers with `Sexp_eval.refer` or as the result of a native. No
  definition and no expansion holds one.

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
| `(syntax-quote form)` | builds a value from a [template](#syntax-quote) |
| `(unquote form)` `(unquote-splicing form)` | only inside [syntax-quote](#syntax-quote) |
| `(fn-shorthand form)` | an [anonymous function](#function-shorthand-evaluation) |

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
- A name is defined once per namespace. Defining a defined or referred name is refused; a
  referred name has its own message, which names its home.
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
- `def` does not name a function: `(def f (fn* [] …))` is an anonymous function, `fn` in the errors
  raised when a call runs and in traces. The refusal of a [direct call](#direct-calls) names the
  definition.

### `recur`

- `recur` must be in tail position of its target, with exactly as many arguments as the target
  binds. For a variadic arity, the rest parameter is one argument.
- `recur` cannot cross a `try`: inside the body, a `catch` or the `finally` of a `try`, its target
  cannot be outside that `try`. A `loop*` or `fn*` inside the `try` is a valid target.

## Macros

- A macro is a definition whose name carries `:macro true` in its metadata as read (`^:macro` or
  `^{:macro true}`): `(def ^:macro m (fn* [x] …))`. A `:macro` value other than the literal `true`
  or `false` is refused.
- The value of a macro must be a function, else it is a `:type` error.
- When a name is declared then defined, both `def`s agree on `:macro` (absent counts as `false`),
  else the definition is refused.
- During analysis, a list whose head is a symbol that resolves, not as a local, to a macro is
  expanded: the macro's function is called with the argument forms, unevaluated, and its result
  replaces the list and is analyzed in turn. A local shadows a macro.
- A macro is usable once its `def` has completed. A use before that (in its own init or the
  metadata of its own `def`, or after a declaration) is refused.
- A macro's name anywhere but at the head of a list is refused.
- A macro receives only its argument forms: `&form` and `&env` do not exist.
- A special form checks its own shape before any macro call among its parts is expanded. So a
  macro call in a `try` is a body form: a `(catch …)` or `(finally …)` that it expands to is not a
  clause, and is refused.
- The result of an expansion is code: `nil`, booleans, numbers, strings, keywords, symbols and
  collections of them. A function or an error value anywhere in it, metadata included, is
  refused.

### Expansion limits and errors

- Expansion has the purity and limits of evaluation, under the same budget. Each expansion in
  progress counts one level of depth. An endless expansion ends as a limit failure.
- A wrong argument count is the `:arity` error of the macro's function.
- An ordinary error raised by a macro's function ends the evaluation with that error. No `try` of
  the form catches it: nothing of the form has been evaluated.

### Locations and traces through expansions

- A form of an expansion keeps the location it carries: an argument form keeps the caller's, and a
  form built by syntax-quote has the location of its template, in the macro's source. A form
  without location (built by a native) is located at the macro call. So is the name in
  `defined_at` when a macro defines a name that has no location. Refusals about such a form
  follow the rule under [Analysis refusals](#analysis-refusals).
- The expansion chain of a form is that of the place where it is analyzed: every form analyzed
  inside the result of an expansion carries that expansion, argument forms included.
- An error raised at a form has in its trace the `Expansion` frames of that form, innermost first,
  then the enclosing `Call` frame, then the `Expansion` frames of that call's form, and so on. An
  `Expansion` frame is labelled with the macro's name and its site is the macro call.
- The trace of an error raised by a macro's function starts with the frames of the function, then
  the `Expansion` frame of the macro. The `Call` frame of the macro function has the macro call as
  its site too.
- An unlocated error raised by a native used directly as a macro is located at the macro call.
- An analysis refusal inside an expansion carries the same expansion chain as an error would
  (`Sexp_eval.refusal.expansions`). The refusal of a result that is not code carries the chain of
  the macro call form: the enclosing expansions, not the offending macro.
- Frame labels and the names in macro messages are the unqualified names of the definitions, even
  when the source writes `ns/x`.

## Syntax-quote

`(syntax-quote form)`, written `` `form ``, is a special form of the kernel that uses no name of
`sexp-lang.core` (SEXP-LANG-ADR-0002). Each evaluation builds a new value from the template
`form`:

- `nil`, booleans, numbers, strings and keywords are themselves.
- `~x`, that is `(unquote x)`, is the value of the expression `x`.
- `~@x`, that is `(unquote-splicing x)`, as an item of a list, vector or set template, is the
  items of the value of `x`, which must be a list, a vector or `nil`, else it is a `:type` error.
  Anywhere else (directly under syntax-quote, as a map key or value) it is refused.
- A list, vector, map or set gives the same kind of collection, built from its templated items. A
  set or map with equal items or keys after evaluation is a `:duplicate-key` error; a
  non-orderable one is a `:not-orderable` error.
- A symbol gives, by the first rule that applies:
  1. a special form name (`catch` and `finally` among them) or `&`: itself;
  2. ending in `#` (`x#`): a [generated symbol](#generated-symbols), the same one for every `x#`
     of this syntax-quote in this evaluation of it;
  3. qualified: a generated symbol is itself; any other one is resolved as in code, an alias
     or a full name becoming the full name of the definition's namespace, and is refused when it
     does not resolve;
  4. resolving, where the syntax-quote stands and ignoring locals, to a definition or a referred
     name: that name qualified by the namespace that defines it, so that it means the same
     wherever the expansion lands (`count` gives `sexp-lang.kernel/count`);
  5. otherwise it is refused.
- In a `(fn-shorthand …)` template, `%`, `%N` and `%&` are themselves.
- Metadata on a templated symbol or collection is templated as the map it is and attached to the
  result. Metadata on an unquote (`^:a ~x`) is refused.
- A templated symbol or collection has the location of its template.

The template is evaluated in source order, map and set templates included (a map: key, value, key,
value, …). The metadata of a template is evaluated before its items, its values in the canonical
order of their keys. A generated symbol takes its number when it is created: an `x#` at its first
occurrence in that order, a `gensym` call when it runs.

The expression of an unquote is ordinary code, analyzed in the scope where the syntax-quote
stands; macro calls in it are expanded. Templates themselves are data: nothing in them is
expanded. A syntax-quote inside an unquote is not nested: it is a new, independent one, with its
own `x#` symbols. A syntax-quote met while walking a template, outside any unquote, is nested and
refused. `unquote` and `unquote-splicing` outside syntax-quote are refused, including in the
expression of an unquote unless an inner syntax-quote encloses them.

## Generated symbols

- A generated symbol is a symbol qualified by the namespace being evaluated, whose name is a
  base, `#` and a decimal counter: `my.ns/x#3`, which is also how it prints. Source code cannot
  write it (SEXP-LANG-ADR-0001): the reader refuses `#` inside a name and at the end of a
  qualified one. Natives that build symbols from strings refuse such names.
- Each namespace has its own counter, which starts at 1 when its evaluation starts and grows by
  one per generated symbol: one per distinct `x#` name per evaluation of a syntax-quote, and one
  per call of the kernel's [`gensym`](kernel.md#strings-and-names).
- Hence generated symbols are unique within an evaluation, equal sources give equal symbols, and
  nothing depends on what other modules did before.
- Unlike in Clojure, `x#` is new at each evaluation of the syntax-quote, not once per reading: two
  expansions of one macro never share a symbol.
- A generated symbol may be bound (`let*`, `loop*`, a parameter, a `catch` name, the self name of
  a `fn*`) and resolves only as a local; unbound, it is an unresolved symbol. It cannot be
  defined with `def`.
- A host makes one with `Sexp_eval.gensym`, whose base is a valid symbol name without `/` or `#`;
  it raises `Invalid_argument` otherwise.

## Function shorthand evaluation

- `(fn-shorthand body)`, written [`#(…)`](#function-shorthand), is an anonymous function whose
  single body form is `body`.
- Its parameters are found by scanning `body` as it stands before any expansion, at any depth,
  quoted parts included. N is the highest N of the symbols `%` (which counts as 1) and `%N` (1 to
  20, without a leading zero); N is 0 when there is none. The parameters are `%1` to `%N`, and
  there is a rest parameter `%&` when `%&` occurs. `%` symbols inside metadata do not count.
  Other symbols that start with `%` are ordinary symbols.
- When N ≥ 1 the first argument is bound under both names `%` and `%1`: two locals with the same
  value, so rebinding one does not affect the other.
- Under `quote`, `%` symbols are data, though they count for the parameters.
- No generated symbol is involved: the reader refuses nested shorthands, and the `%` names follow
  ordinary shadowing.

## Expansions

- The expansion of a top-level form is the form with every macro call replaced, at any depth, by
  its final expansion. Special forms, `syntax-quote` and `fn-shorthand` included, stay as
  written. Macro calls in the expression of an unquote are replaced; templates are not.
- It is printed with the [canonical printer](#canonical-printing-of-data), one line per top-level
  form. A `def` keeps its name and metadata as written.
- The canonical printer does not print metadata, so the metadata of a definition's name
  (`^:macro`, `^:private`) does not appear in a printed expansion.
- A map or set literal whose expanded keys or items are equal or not orderable is left as
  written. Evaluating it is the `:duplicate-key` or `:not-orderable` error.
- `Sexp_eval.eval_expanded` returns the expansion that was evaluated together with the value. It
  is one analysis: the generated symbols in the expansion are those that ran. For a top-level
  `do`, the expansion is the `do` of its subforms' expansions.
- Printing the expansion of a file twice gives identical bytes.

## Calls

- A call evaluates its head, then its arguments, then checks that the head is a function and has
  an arity for the count. `:not-callable` and `:arity` errors are therefore raised after the
  arguments ran.
- Only functions, closures and natives, are callable. Calling a keyword, a map, a set, a vector
  or any other value is a `:not-callable` error.
- A count no arity accepts is refused during analysis in a [direct call](#direct-calls) that is
  checked there. In any other call, one made by a native included, it is an `:arity` error naming
  the function and the count. For a native of an interface, the core checks its declared arities
  before calling it. When a fixed arity and the variadic arity both accept a count, the fixed one is
  called.
- A call in tail position of a function body is a tail call: it consumes no nesting depth,
  whatever it calls. `recur` is the explicit, checked form of it.
- A call that a native makes back into language code (`Sexp_eval.apply`) is not a tail call: it
  counts one level of depth.

### Direct calls

A direct call is a call whose head is a symbol that resolves to a definition, to a native or to the
self name of an enclosing `fn*`. Analysis checks its count of arguments against what the name is
known to be at that point:

| Head | Check |
|---|---|
| a definition whose value is a function written in the language | against the arities of the function |
| a native of an interface, or a definition whose value is one | against the declared arities |
| the self name of an enclosing `fn*`, as in a recursive call in a `defn` | against all the arities of that `fn*`, whichever body the call stands in |
| a name whose value is a function made with `Sexp_eval.native` | none: it declares no arity |
| a name whose value is not a function | none: the call is a `:not-callable` error when it runs |
| a definition without a value yet: only declared, or used inside its own `def` | none: such calls are listed below |

A call with any other head is not a direct call, and analysis does not check its count. The self name
is the only local that is checked: a binding, a parameter or a `catch` name is not, even when it
shadows a definition or a self name. Nor is a head that is not a symbol, a macro call that expands to
one included.

- A count that no arity accepts is [refused](#analysis-refusals). A definition may be of the
  namespace, referred by it or by the host, or named by a qualified symbol.
- A self name is known in every body of its `fn*`, in the functions nested there included, except
  where a parameter, a binding, a `catch` name or the self name of an inner `fn*` shadows it.
- The message names a self name as the `fn*` writes it, which for a `defn` is the name defined; a
  [generated symbol](#generated-symbols) is written in full. It names a definition or a native by
  its unqualified name, whatever the source writes and whatever name the function has: after
  `(def f (fn* [x] x))`, `(f)` is refused with `wrong number of arguments (0) passed to f`.
- The check is the same wherever the call stands in code and whether or not it would run: in a
  function body, in a branch never taken, in the metadata of a `def`, in the expression of an unquote,
  in the result of an expansion. A list under `quote` or in a [syntax-quote](#syntax-quote) template
  is data.
- Each argument form counts as one argument, a macro call included.
- A macro call is not a direct call: a wrong count is an
  [error of its expansion](#expansion-limits-and-errors).
- A name is defined once and a self name is always its own function, so the function checked is the
  one that the call would enter. A count checked against arities is refused exactly when the entry
  of that function, once the arguments have run, would raise the `:arity` error, and a call that
  passed never raises it at that entry. It may still end with the `:arity` error of another call,
  made while the function runs: after `(def f (fn* [x] (let* [g (fn* [y] y)] (g))))`, `(f 1)` passes
  the check and ends with the error of `(g)`.
- The check does not prove that no call miscounts. A call that is not direct is not checked: a wrong
  count is the `:arity` error when it runs. Nor are the direct calls of a definition without a value
  yet; when one runs, a wrong count for the value defined since is the `:arity` error, and the lack
  of a value the `:undefined` error. They are:
  - a call of a definition by its name inside its own `def`, where that name is not the self name of
    an enclosing `fn*`: `(def f (fn* [x] (f)))`, or `(my.ns/f)` in the `defn` of `f` in `my.ns`;
  - a call of a name that is only declared, as in mutual recursion.
- The refusal reaches the host as every analysis refusal does
  ([outcomes](host-interface.md#outcomes)). No option of the host changes the check.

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

`ex-info`, `ex-message`, `ex-data`, `ex-cause`, `ex-category` and `ex-location` are
[kernel natives](kernel.md#errors-and-metadata).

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
| `:capability` | a revoked capability is used, or a definition would hold a capability |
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
- The trace also holds [`Expansion` frames](#locations-and-traces-through-expansions) for forms
  that come from macro expansions.
- A frame is labelled with the function's name, `fn` without one. Its site is the call form; it
  is absent for a call made by a native through `Sexp_eval.apply`.
- A tail call to a function written in the language replaces the frame of its caller. A tail
  call to a native keeps it: the native's frame goes above its caller's, so that the trace of an
  error raised by a native tells who called it. A call that fails before entering its function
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
- Analysis works under the same limits as evaluation. In the check of a [direct call](#direct-calls),
  counting the arguments and comparing the count with each arity are part of that work: a limit
  found exhausted there is a limit failure, even when the count would have been refused. Limits are
  checked at intervals, so a short check may end with its refusal first.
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
  branches of an `if` in tail position) adds none, and a tail call replaces its caller (a native in tail position returns before
  its caller's level is given back, so it uses no more than a call elsewhere).
- Analysis also counts one level per nested form, and each expansion in progress counts one.
  Building a syntax-quote template counts one level per nested collection of the template.
- Building the trace of an error counts against the time and memory limits.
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
- a reader refusal or an analysis error, both located; an analysis error also carries the
  [expansions](#locations-and-traces-through-expansions) it comes from;
- a load refusal (`Load_refusal`), for a [refusal while loading](#load-refusals), without location
  for the host's own request.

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
`REASON`, `CATEGORY` and `TYPE` stand for the offending text, count or type (`N` and `M` in
decimal; `TYPE` as in [Errors the core raises](#errors-the-core-raises)); `...` is literal.

- A refusal about a form is located at that form when it carries a location. When it carries none
  (a number, string, keyword, boolean or `nil`, or a form built by a native), the refusal is
  located at the enclosing special form's list, or, inside an expansion, at the macro call.
- A symbol with metadata is located at the symbol itself, and a collection with metadata at its
  own opening delimiter, not at the `^`.
- A special form checks its own shape (the number and kind of its direct parts, binding names,
  parameter lists and `recur` counts) before its parts are analyzed: `(if nope 1 2 3)` is the
  malformed `if`, `(let* [a nope b] 1)` the odd bindings, and a `recur` with a wrong count is
  refused for the count whatever its arguments contain.
- A [direct call](#direct-calls) resolves its head, then checks its count, before its arguments are
  analyzed and the macro calls among them expanded: `(f (g nope))` with a wrong count for `f` is
  refused for that count.
- When a top-level form has several refusals, the first one met depth-first, left to right, is
  reported. Left to right is the source order, in map and set literals too.
- The metadata map of a `def` name or of a template is the exception: a form carries its metadata as
  one merged map value, which keeps no source order. Its entries are analyzed in the canonical order
  of their keys, as they are evaluated: `(def ^{:z (f) :a nope} t 1)` is refused for `nope`, whatever
  the count that `f` takes. So are the entries of a map and the items of a set that a native built
  for an expansion.

| Case | Message | Located at |
|---|---|---|
| unresolved symbol | `unresolved symbol: …` | the symbol |
| unresolved symbol naming a [deliberate difference](#deliberate-differences) | `… is not supported: REASON` | the symbol |
| special form name not at the head of a list | `… is a special form and cannot be used as a value` | the symbol |
| reserved name defined or bound | `… is a special form and cannot be defined or bound` | the symbol |
| symbol ending in `#` outside syntax-quote | `… is only valid inside syntax-quote` | the symbol |
| declared name declared again | `… is already declared in this namespace` | the name |
| other second definition or declaration | `… is already defined in this namespace` | the name |
| definition or declaration of a referred name | `… is already referred from … in this namespace` | the name |
| `:private` neither `true` nor `false` | `malformed def: :private must be true or false` | the name |
| declaration and definition disagree on `:private` | `… is declared and defined with different :private values` | the name |
| `ns` not the first form of a module | `ns is only allowed as the first form of a module` | the `ns` list |
| private name of another namespace | `… is private to …` | the symbol |
| `:refer` of a name the namespace does not define, or only declares | `… does not define …` | the referred name |
| `:refer` of a private name | `… is private to …` | the referred name |
| `:refer` of a name also referred implicitly | `… is already referred from … in this namespace` | the referred name |
| qualified symbol that does not resolve in a template | `cannot resolve … in syntax-quote` | the symbol |
| `def` not at top level | `def is only allowed at top level` | the `def` list |
| `recur` outside tail position | `recur must be in tail position` | the `recur` list |
| `recur` without a target | `recur has no enclosing loop* or function` | the `recur` list |
| `recur` with a wrong count | `recur takes N arguments here, not M` | the `recur` list |
| `recur` across `try` | `recur cannot cross try` | the `recur` list |
| direct call with a count that no arity accepts | `wrong number of arguments (N) passed to NAME` | the call's list |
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
| `:macro` neither `true` nor `false` | `malformed def: :macro must be true or false` | the name |
| declaration and definition disagree on `:macro` | `… is declared and defined with different :macro values` | the name |
| generated symbol as `def` name | `a generated symbol cannot be defined` | the name |
| macro used before its definition | `macro … is used before its definition` | the head symbol |
| macro name not at the head of a list | `… is a macro and cannot be used as a value` | the symbol |
| function or error value in an expansion | `the expansion of … contains a value that is not code: TYPE` | the macro call |
| shape of `syntax-quote` | `malformed syntax-quote: expected (syntax-quote form)` | the special form's list |
| shape of `unquote` | `malformed unquote: expected (unquote form)` | the special form's list |
| shape of `unquote-splicing` | `malformed unquote-splicing: expected (unquote-splicing form)` | the special form's list |
| shape of `fn-shorthand` | `malformed fn-shorthand: expected (fn-shorthand form)` | the special form's list |
| `unquote` outside syntax-quote | `unquote is only valid inside syntax-quote` | the `(unquote …)` list |
| `unquote-splicing` outside syntax-quote | `unquote-splicing is only valid inside syntax-quote` | the `(unquote-splicing …)` list |
| `~@` not an item of a list, vector or set | `unquote-splicing is only valid inside a list, vector or set` | the `(unquote-splicing …)` list |
| unresolved bare symbol in a template | `cannot resolve … in syntax-quote: use …# for a generated local, ~'… for the bare symbol` | the symbol |
| nested syntax-quote | `nested syntax-quote is not supported` | the inner `(syntax-quote …)` |
| metadata on an unquote | `metadata on an unquote is not supported` | the `(unquote …)` or `(unquote-splicing …)` list |

A `catch` clause is malformed when its category is not a keyword or its name is missing or is not
a symbol without namespace. A special form name as that name is the reserved-name refusal.

Host interop such as `(.method x)`, `(Class/static x)` or `(Class. x)` gets a reader refusal or
`unresolved symbol: …`. `()` in code is not an empty call: it evaluates to itself.

### Load refusals

Message texts are the contract. A load refusal is located at the offending form; a form without
location (a keyword, for one) is located at the enclosing spec, clause or `ns` list. Only the
refusals of the host's own request have no location. `…` and `REASON` stand for the offending
text and the reason given by the host; `...` is literal.

| Case | Message | Located at |
|---|---|---|
| wrong order or kind of the direct parts, or a clause that is not a list headed by a keyword | `malformed ns: expected (ns name docstring? attributes? (:require spec...)...)` | the `ns` list |
| name of the module | `malformed ns: the name must be a symbol without namespace` | the name |
| `:sexp-lang/core` neither `true` nor `false` | `malformed ns: :sexp-lang/core must be true or false` | the attribute map |
| docstring and `:doc` | `malformed ns: both a docstring and a :doc attribute` | the attribute map |
| `:use` `:import` `:refer-clojure` `:gen-class` `:load` `:require-macros` | `… is not supported: a namespace has only :require clauses` | the clause |
| any other clause keyword | `malformed ns: unknown clause …` | the clause |
| spec that is not a vector starting with a symbol without namespace, or option without value | `malformed ns: expected [namespace :as alias :refer [name...]]` | the spec |
| keyword as the value of `:refer` | `:refer :all is not supported: refer names explicitly` | the spec |
| unknown option | `malformed ns: unknown option … in a require` | the spec |
| repeated option | `malformed ns: option … given twice` | the spec |
| alias | `malformed ns: an alias must be a symbol without namespace` | the option's value |
| value of `:refer` | `malformed ns: :refer needs a vector of symbols without namespace` | the option's value |
| namespace required twice | `malformed ns: … is required twice` | the second spec |
| alias used twice | `malformed ns: alias … is used twice` | the second spec |
| alias equal to the full name of another known namespace | `alias A is the name of a namespace` | the alias |
| name referred twice | `malformed ns: … is referred twice` | the second occurrence |
| the kernel in a spec | `sexp-lang.kernel is referred implicitly and cannot be required` | the spec |
| `sexp-lang.core` in a spec | `sexp-lang.core is referred implicitly and cannot be required` | the spec |
| first form that is not `ns` | `module … does not start with an ns form` | that first form; the requiring spec for an empty source |
| resolver failure | `namespace … cannot be found: REASON` | the requiring spec; the `ns` list for the implicit `sexp-lang.core` |
| another name declared | `the source resolved for … declares namespace …` | the requiring spec |
| cycle, named from its first module back to it | `cyclic require: a -> b -> a` | the requiring spec |
| require refused by the host | `namespace … cannot be required from …: REASON` | the requiring spec |
| implicit `sexp-lang.core` required by a module without it | `… states {:sexp-lang/core false} but requires …, which uses sexp-lang.core` | the spec |
| load or require of the root namespace | `… is the root namespace` | the requiring spec |
| load of a native namespace | `… is a native namespace of the host` | no location |
| no kernel interface | `the host does not provide sexp-lang.kernel` | no location |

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
| `&form` `&env` | `a macro receives only its argument forms` |
| `println` `print` `prn` `pr` `printf` `slurp` `spit` `read-line` `flush` `newline` | `evaluation has no input or output` |
| `rand` `rand-int` `rand-nth` `shuffle` `random-uuid` | `evaluation is deterministic` |
| `future` `promise` `pmap` `pcalls` `locking` `time` `System/currentTimeMillis` `Thread/sleep` | `evaluation has no clock, thread or process` |
| `unchecked-add` `unchecked-multiply` `bigint` `bigdec` `long` `int` `short` `byte` | `integers are exact and of any size` |

### Errors the core raises

These are ordinary errors, raised during evaluation. `TYPE` is one of `nil`, `boolean`, `number`,
`string`, `keyword`, `symbol`, `list`, `vector`, `map`, `set`, `function`, `error`, or the type
name of an opaque value (`capability` for a capability). The [kernel reference](kernel.md) lists
the errors of its natives. `NAME` is the
function's name, or `fn` when it has none. `N` is a decimal count. `…` is the value, printed: for
a duplicate, the second one; for a value that is not orderable, the innermost offending one (the
`##NaN`, function or error itself).

| Category | Message | Located at |
|---|---|---|
| `:arity` | `wrong number of arguments (N) passed to NAME` | the call |
| `:not-callable` | `cannot call a TYPE` | the call |
| `:type` | `throw expects an error, not a TYPE` | the `throw` |
| `:undefined` | `NAME is declared but not defined yet` | the symbol |
| `:type` | `a macro must be a function, not a TYPE` | the `def` |
| `:type` | `unquote-splicing needs a list or a vector, not a TYPE` | the `~@` |
| `:duplicate-key` | `duplicate key in a map: …` | the literal or template |
| `:duplicate-key` | `duplicate item in a set: …` | the literal or template |
| `:not-orderable` | `not orderable: … cannot be a map key or set item` | the literal or template |
| `:not-orderable` | `not orderable: …` (raised inside a native) | the call |
| `:arithmetic` | `division by zero` (raised inside a native) | the call |
| `:capability` | `a definition cannot hold a capability` | the `def` list |
| `:capability` | `capability … is revoked` (raised by `Capability.check`) | the call |
| `:type` | `expected a capability, not a TYPE` (raised by `Capability.check`) | the call |
