# Test engine vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors)
and [Reuse](../../docs/reuse.md#known-answer-vectors).

- `statement-accepted.tsv` records 30 canonical statements, their classes and their reasons
  (or `-` for no reason).
- `statement-refused.tsv` records 107 byte strings and the exact message of the first failed check.
- `key.tsv` records a minimal run, a scenario run and single-field variants, with their keys.
  The scenario also appears with a file given by the request, at two different paths.
  It fixes both `u64` run fields at the largest integer in separate vectors; their respective
  successors are in `key-refused.tsv`.
- `key-refused.tsv` records malformed run encodings with their exact diagnostics.
- `pass-entry.tsv` records entries with and without a statement, with their keys and file counts.
- `pass-entry-refused.tsv` records malformed entry encodings with their exact diagnostics. Entry
  diagnostics that depend on the filename or the run's expected file names are tested at lookup.
- `encode.pl` writes all six files from the format documents. It shares no code with the library,
  uses the store's `cas-test-tool hash-blob` for the two BLAKE3 digests, and
  applies the document's ordered checks to its mutations of accepted statements.
- `check.sh` regenerates the files in a temporary directory, compares each byte for byte with
  the committed copy, and fails if any differs.

From the repository root, with Perl and the restored `content-addressed-store-testkit:tool`:

```sh
perl system/test-engine/tests/vectors/encode.pl /absolute/path/to/cas-test-tool
sh system/test-engine/tests/vectors/check.sh /absolute/path/to/cas-test-tool
```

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
