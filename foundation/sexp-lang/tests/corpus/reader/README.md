# Reader corpus

Cases for `Sexp_reader`, run by `tests/reader_test.ml`. Each case gives an input and what the
reader must return for it: the canonical printing and location of every top-level value, or the
refusal. Every expectation is derived from the language specification (reader, values, canonical
order, numbers), its clarifications of both rounds (items G, C, L, N, S, D, M, K and R, quoted
below by their number) and SEXP-LANG-ADR-0001, never from the output of an implementation.

## Files

| File | Theme |
|---|---|
| `01-syntax.cases` | `nil`, `true`, `false`; whitespace, comma, comments, `#_`; where a token ends |
| `02-numbers.cases` | integers, ratios, doubles, `##Inf` `##-Inf` `##NaN`; canonical printing; number refusals |
| `03-symbols-keywords.cases` | allowed characters, namespaces, `/`, signs, dots, `#`, ASCII only, `::` |
| `04-strings.cases` | escapes, `\uXXXX`, several lines, raw control characters, unterminated strings |
| `05-collections.cases` | nesting, canonical order, odd maps, duplicates, `##NaN`, delimiters |
| `06-code-notations.cases` | quote, syntax-quote, unquote, unquote-splicing, metadata, `#(…)` |
| `07-refusals.cases` | every row of the refusal table, at a location that pins lines and columns |
| `08-data-profile.cases` | symbols as data, invalid last form, varied values for the round trip |
| `09-locations.cases` | lines, columns, tabs, CR, wide characters, invalid UTF-8 |

The driver reads every `*.cases` file of the directory, in name order. Limits, annotations
(nested locations, metadata, literal forms) and determinism are checked by the driver itself.

## Format

A file is UTF-8 text, one directive per line. A line that is empty or starts with `#` is ignored.
No line ends with a space, a tab or a carriage return. A directive is a word, one space, and the
rest of the line.

```
case quote-symbol
in 'x
code 1:1 (quote x)
data ! 1:1 not a data value: quote
```

- `case ID` starts a case. `ID` is made of `a-z`, `0-9` and `-`, and is unique in the corpus.
- `in TEXT` gives the input, **escaped** (below). Several `in` lines are concatenated with
  nothing between them. `in` alone is the empty input. `in` lines come before the expectations.
- An expectation line starts with the profile it holds for: `code`, `data`, or `both` when the
  two profiles return the same result. A case says nothing about a profile it does not name.
  The rest of the line is **verbatim** (no escape) and is one of:
  - `LINE:COLUMN TEXT`: the next top-level value, where it starts and its canonical printing
    (what `Sexp_printer.to_string` returns; `Sexp_printer.document` puts one per line);
  - `! LINE:COLUMN MESSAGE`: the refusal, where it is located and its exact message;
  - `-`: the input is accepted and holds no value.
- For one profile, the expectations are either `-` alone, or values in source order, optionally
  followed by one refusal, which is last.

### Input escapes

In an `in` line, a backslash starts one of these escapes and nothing else:

| Escape | Byte |
|---|---|
| `\n` | line feed, 0A |
| `\t` | tab, 09 |
| `\r` | carriage return, 0D |
| `\s` | space, 20 (needed for a space that ends the line) |
| `\\` | backslash, 5C |
| `\xHH` | the byte `HH`, two hexadecimal digits |

Every other byte stands for itself, so non-ASCII text is written as is and invalid UTF-8 as
`\xHH`. A backslash of the input is therefore doubled: the source `"a\nb"` (a string with an
escape) is written `in "a\\nb"`, while `in "a\nb"` is a string that holds a raw line feed.

Expectation lines need no escape: a canonical printing never holds a raw line feed, tab or other
control character (U+0000 to U+001F, U+007F), since the printer escapes them, and the messages
of the corpus hold none either.

### Values followed by a refusal

When an input holds valid forms and then an invalid one, the case lists the valid leading
values, then the refusal. The driver checks that:

- `Sexp_reader.all` raises the refusal and so reports no value, in both profiles;
- in the code profile, `Sexp_reader.next` returns exactly the listed values, then raises the
  refusal;
- in the data profile, `start`/`next` raise the refusal after returning the listed values or
  only the first of them: `next` may refuse as soon as it is called (R1).

An input that is not valid UTF-8 lists no value: `start` refuses it before any form is read.
`start` raises no other refusal, in either profile.

### Locations

Lines and columns start at 1. A column counts Unicode scalar values, a tab counts as one, and
only a line feed ends a line. Every expectation gives an exact location. The location of a value
is where its form starts: the first `^` of a form with metadata (L2), the prefix of a quoted
form, the `#` of a set or of `#(…)`.

## What the driver checks for each case

For each profile the case names: the result of `Sexp_reader.all`; the same input through
`start` and `next`, and that both agree on accepted inputs; `Sexp_printer.document` of the values
against the expected lines; the source name of every location; that every symbol and collection,
at every depth, keys and items included, carries a location, with no metadata and no literal
forms in the data profile, and in the code profile with literal forms on every map and set and
on nothing else (K3). For every accepted **data** case:
print, read back with the data profile, print again; the bytes are identical, twice, and the
values read back are equal to the originals (when a value equals itself, which one that holds
`##NaN` does not).

## Where the rules are exercised

Most cases sit at line 1, where a short input is easiest to review. `07-refusals.cases` repeats
every refusal row after the two lines `:ok` and `"é😀" `, so at line 2, column 6 or later; the
cases added for the clarifications use the same opening where a location is the point.

| Rule | Files |
|---|---|
| C1, C2 characters | `09-locations`, `07-refusals` |
| C3 comments | `01-syntax` |
| C4, L1 strings | `04-strings`, `07-refusals` |
| L2, M1, M2 metadata | `06-code-notations`, `07-refusals`; M2, M3 and annotation locations in the driver |
| L3, S6 function shorthand | `06-code-notations`, `07-refusals`, `03-symbols-keywords` |
| L4, L5, K1, K2 collections | `05-collections`, `07-refusals` |
| L6 prefixes | `01-syntax`, `08-data-profile` |
| N1 to N6 numbers | `02-numbers`, `07-refusals` |
| S1 to S5 names | `03-symbols-keywords`, `01-syntax` |
| D1, D2 dispatch | `07-refusals`, `02-numbers` |
| K3, R1, R2, R3 | the driver (annotations, `next`, exact nesting depth, `#_ #_ a b`) |
| G1 locations, G3 | every refusing case; `09-locations` for a token cut by a character |
| C5 first offending character | `09-locations` |
| C6, C7 string escapes | `07-refusals`; the driver for an escape character that is a line feed, a space or a control character, which an expectation line cannot hold |
| N7 exact precedence | `02-numbers` |
| S7, S8, S9 | `03-symbols-keywords`, `06-code-notations` |
| D3, M4, M5 | `07-refusals`, `06-code-notations` |

A limit failure is not a refusal (G2): it has no location and no message, so no corpus case; the
driver checks the exception and its kind.

## Two readings that are now rules

The first version of the corpus encoded two readings by analogy. Both are now stated:

- **G1**: the end of the input after stacked prefixes is located at the innermost prefix. `''` at
  the end of the input is refused at the second `'` (`inner-prefix-at-end-of-input`,
  `end-of-input-after-the-innermost-prefix`), as `^:a ^` is at the last `^`.
- **N7, rule 4**: a number attempt that contains a `.` without a digit on both sides gets
  `a decimal point needs digits on both sides`, wherever the point is: `1.`, `.5`, `+.5`,
  `1.e5`, `.5e3`, `1.x`, `1..2`, `1.N`. It comes after hexadecimal, radix and a suffix on a valid
  literal, and before leading zero, zero denominator and the generic message.

## Left out

Inputs that the specification and its two rounds of clarifications still do not decide, or
decide only by combining two rules that pull apart, have no case:

- `#:` followed by a non-ASCII character (D3 says "whatever follows", C5 says the character
  after `#` is checked first); `#` directly followed by an unsupported character such as U+00A0
  (C5, or "`#` before whitespace" of D1);
- the order of the rules inside one part of a name (`a/1.`: first character or interop);
- `%/y` inside `#(…)`: a symbol qualified by a namespace named `%`;
- metadata separated from the next `^` by a discarded form (`^:a #_x ^:b y`): one stack or two,
  for the location of a refusal and for the depth;
- how the memory limit is measured: the driver only checks a very large input against a very
  small limit.
