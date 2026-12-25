# `inspector definitions` fixtures

These are hand-written token streams for [the inspector contract](../../../../build-testkit/README.md#what-describe-printed-and-where-a-module-defines).
The test compares complete, literal tab-separated outputs in source order.

- `module.sexp` places lookalike definitions in a line comment, a string, a `comment` form,
  a vector, and a form discarded by `#_`. It includes a `defn-` and both private metadata
  spellings. The public definitions are `value` (3:6), `public-false` (6:25),
  `public-nested` (7:32), `public-macro` (12:18) and `multi-line` (14:3).
  `:private false` and a nested `:private true` leave the definitions public. On line 12,
  `é` and `🙂` each take one column, as do the two literal tabs before the name.
- `unmatched-bracket.sexp` and `unclosed-string.sexp` each have one public definition at
  2:6 and then malformed text. Neither is refused.
- `missing.sexp` is deliberately absent. Opening it must fail with the system's
  file-not-found message.
