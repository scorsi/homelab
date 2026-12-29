# Test engine vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors)
and [Reuse](../../docs/reuse.md#known-answer-vectors).

- `statement-accepted.tsv` records 30 canonical statements, their classes and their reasons
  (or `-` for no reason).
- `statement-refused.tsv` records 107 byte strings and the exact message of the first failed check.
- `key.tsv` records a minimal run, a scenario run and single-field variants, with their version 2
  keys. The scenario also appears with a build configuration given by the request: the same
  bytes at two paths, and bytes differing by one byte at the same path.
  It fixes both `u64` run fields at the largest integer in separate vectors; their respective
  successors are in `key-refused.tsv`.
- `key-refused.tsv` records refused run encodings with their exact diagnostics, including a
  version 1 encoding and malformed references for a build configuration.
- `pass-entry.tsv` records entries with and without a statement, with their keys and file counts.
- `pass-entry-refused.tsv` records malformed entry encodings with their exact diagnostics. Entry
  diagnostics that depend on the filename or the run's expected file names are tested at lookup.

## The binary formats: an encoder

`key.tsv`, `key-refused.tsv`, `pass-entry.tsv` and `pass-entry-refused.tsv` are made by an
encoder that shares no code with the library. It is in
[`test-testkit/src/vectors/`](../../../test-testkit/src/vectors/): the table at the head of
`vectors_key.ml` states what each vector of the run key is made of, and that of
`vectors_pass.ml` each vector of the pass entry. It computes BLAKE3 with the store's
`cas-test-tool hash-blob`.

[`checks vectors`](../../../test-testkit/docs/checks.md#vectors) makes the files again and
compares each byte for byte with the committed copy. A vector is added or changed in the
table of its module; the case then fails, and the file that the encoder made is in the
directory of the case under `WORK`, to review and to commit.

```sh
"$CHECKS" vectors /absolute/path/to/cas-test-tool "$PWD/system" "$WORK"
```

## The statement: data

`statement-accepted.tsv` and `statement-refused.tsv` have no encoder: a vector of a text format
is its own oracle. A new one is written by hand, its bytes in lowercase hexadecimal, at its
place in the order of the names, with its class and reason or its message taken from the
[format document](../../docs/formats.md#known-answer-vectors), and reviewed against it. The
table below is updated with it.

The refused statement vectors are counted by the check they reach first. Some checks share a message.

| Check | First failure | Vectors |
|---:|---|---:|
| 1 | Statement length | 4 |
| 2 | First line or magic prefix | 17 |
| 3 | Decimal version syntax | 10 |
| 4 | Unsupported version | 5 |
| 5 | No bytes for a class | 1 |
| 6 | Unterminated class line | 1 |
| 7 | Class prefix | 8 |
| 8 | Unknown class | 13 |
| 9 | Unterminated reason line | 3 |
| 10 | Reason prefix | 8 |
| 11 | Reason on a pass | 2 |
| 12 | Empty reason | 2 |
| 13 | UTF-8 | 23 |
| 14 | Control byte | 7 |
| 15 | Trailing bytes | 3 |
