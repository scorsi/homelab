# Language reference

This covers source text, notations, numbers, values, equality and canonical order, canonical
printing of data, reader limits and the reader's refusals. Evaluation, macros, namespaces and the
standard library are not described yet.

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

What these five heads mean is not described yet.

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
- `NaN` equals nothing, itself included. A function equals only itself.

## Canonical order

A value is orderable when it contains, at any depth, no function, capability, `NaN` or opaque
value without a host order (SEXP-LANG-ADR-0001). A `NaN` inside metadata or literal forms does
not count.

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

## Limits

- Every read is given explicit limits: time (against a clock the host supplies), memory and
  nesting depth. None has a default; a missing limit is an error before reading.
- Exceeding one is a limit failure, never a syntax error, and reports no value.
- A limit failure is not a refusal. It has a kind (time, memory or depth), no location and no
  message.
- The reader counts one level of depth per collection and per prefix (`'`, `` ` ``, `~`, `~@`,
  `^`, `#_`, `#(`). A form nested N levels deep needs a maximum depth of at least N.
- Each prefix counts one level for the form it applies to, stacked ones included: `^:a ^:b x`
  and `''x` put `x` two levels deep, and `#_ #_ a b` reads the second `#_` one level inside the
  first.
- A limit failure wins over a syntax error found deeper than the limit.

## Refusals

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
