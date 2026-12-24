# Result statement vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors).

- `statement-accepted.tsv` records 30 canonical statements, their classes and their reasons
  (or `-` for no reason).
- `statement-refused.tsv` records 107 byte strings and the exact message of the first failed check.
- `encode.pl` writes both files from the format document. It shares no code with the library and
  applies the document's ordered checks to its mutations of accepted statements.
- `check.sh` regenerates both files in a temporary directory, compares both byte for byte with the
  committed copies, and fails if either differs.

From the repository root, with Perl:

```sh
perl system/test-engine/tests/vectors/encode.pl
sh system/test-engine/tests/vectors/check.sh
```

The refused vectors are counted by the check they reach first. Some checks share a message.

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
