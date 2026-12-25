# `inspector data` fixtures

The inputs and the test's literal expected outputs follow [the inspector contract](../../../../build-testkit/README.md#what-describe-printed-and-where-a-module-defines).

| Input | Hand-written contents and expected behavior |
|---|---|
| `values.sexp` | A map with a vector and a list, a nested map, all three empty collections, and number, keyword, string and symbol tokens. Their spelling (including string escapes), paths and traversal order are preserved. The second map uses a comma, tab and carriage return between forms and a literal tab inside a string. |
| `empty.sexp` | Zero bytes: no output. |
| `empty-map.sexp` | `{}` and LF: one line, with an empty path. |
| `not-a-map.sexp` | A top-level vector. |
| `nested-order.sexp` | A map within a vector has descending keyword keys. |
| `duplicate-key.sexp` | A map within a list has equal keyword keys. |
| `non-keyword.sexp` | An inner map has a symbol key. All three key cases report `keys out of order`. |
| `odd-map.sexp` | Only a key, with no value. |
| `open-bracket.sexp` | An opening map brace with no matching close. |
| `open-string.sexp` | An opening quote with no matching close. |
| `trailing-form.sexp` | A second form after the map. |
| `dispatch.sexp` | A value starting with `#`, written as a set. |
| `quote.sexp` | A quoted value. |
| `metadata.sexp` | A `^` outside a string. |
| `deref.sexp` | An `@` outside a string. |
| `unquote.sexp` | A `~` outside a string. |
| `backslash.sexp` | A `\` outside a string. |
| `comment.sexp` | A `;` outside a string. |
| `invalid-utf8.sexp` | `7b 3a 61 20 22 ff 22 7d 0a` in hex: `ff` in an otherwise quoted value. These twelve cases report `unreadable form`. |
| `no-final-lf.sexp` | A valid first line, then `{:b}` without LF: report `no line feed at the end` on line 2 before parsing the odd map. |
| `first-bad-line.sexp` | A valid first line, a vector on line 2, then `{:b}` without LF: report `not a map` on line 2 before considering line 3. |

Every refused input must produce empty stdout, including the two with a valid first line.
