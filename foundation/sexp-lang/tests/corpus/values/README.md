# Vectors of the canonical printer

Read by `tests/value_test.ml` (group `printer`). No vector comes from the output of an implementation
of `sexp-lang`.

## Format

Every file is UTF-8 text with LF line ends. A line starting with `#` is a comment; an empty line is
ignored. Every other line is `input<TAB>expected`: everything after the first tab, to the end of the
line, is the exact text the canonical printer must produce.

| File | Input | Expected |
|---|---|---|
| `doubles-hand.tsv` | the 64 bits of a finite, non-zero double: 16 hexadecimal digits, most significant first | its canonical text |
| `doubles-generated.tsv` | as above | as above |
| `strings.tsv` | the bytes of a string, valid UTF-8, in hexadecimal (`-` for the empty string) | its canonical text, quotes included |

For each double vector the test also prints the opposite double and expects the opposite sign on the
same text: the rule prints the sign apart from the digits.

## Rule checked

From `src/sexp_printer.mli` and the step 1 specification of M0004 (sections 3 and 5):

- A finite, non-zero double prints an optional `-`, then the shortest decimal digits `d1 d2 … dn` that
  read back as the same double (among those of `n` digits the nearest; on a tie the even last digit),
  placed by the decimal exponent `e` of `d1`: positional notation with at least one digit on each side
  of the point when `-7 ≤ e ≤ 20`; otherwise `d1.d2…dn` (or `d1.0`), `e` and the exponent, without `+`
  and without leading zero.
- A string prints between double quotes; `"` and `\` are preceded by `\`; LF, tab and CR are `\n`, `\t`
  and `\r`; the other characters below U+0020, and U+007F, are `\u00XX` with lower-case hexadecimal
  digits; every other character is written as its UTF-8 bytes, U+0080 to U+009F included.

## How each oracle was derived

- `doubles-hand.tsv`: each expected text was written by hand from the rule above, from a decimal
  literal whose shortest digits are known (`1e21` → digits `1`, `e = 21` → `1.0e21`; `1e20` → `e = 20` →
  `100000000000000000000.0`; `1e-7` → `e = -7` → `0.0000001`; `1e-8` → `1.0e-8`; `5e-324` →
  `5.0e-324`; …). Node.js 24 turned each literal into its 64 bits, and a second, independent
  derivation (below) gave the same 50 texts.
- `doubles-generated.tsv`: 601 doubles drawn by a script from a fixed 64-bit linear congruential
  generator (random bit patterns, powers of ten from 1e-30 to 1e30 with mantissas `1`, `-7.25` and
  `9.999999999999999`, random mantissas, short decimals, powers of two down to the subnormals). The
  digits and the exponent come from ECMAScript's `Number.prototype.toExponential()` without argument
  in Node.js 24 (V8), which is specified to give the fewest digits that identify the double, the
  nearest candidate, and the even one on a tie: the same definition as `Sexp_number.shortest_decimal`.
  The script then lays the digits out with the rule above. V8 is an oracle independent of this
  repository; it is not an implementation of the printer under test.
- `strings.tsv`: written by hand from the rule above, one rule or one combination per line.
