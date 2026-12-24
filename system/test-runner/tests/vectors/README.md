# Runner format vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors).
Rows are sorted by name. `-` stands for an empty byte string; other byte strings are in lowercase
hexadecimal. A refused row gives the exact message of its first failed check.

| Files | Accepted | Refused | Accepted rows record |
|---|---:|---:|---|
| `declaration-accepted.tsv`, `declaration-refused.tsv` | 8 | 214 | The bytes of the declaration |
| `host-paths-accepted.tsv`, `host-paths-refused.tsv` | 8 | 20 | The bytes and path count |
| `report-accepted.tsv`, `report-refused.tsv` | 143 | 284 | The bytes, event count and finished flag |

`encode.pl` writes all six files from the format document and the common language reference.
It shares no code with the runner or language libraries. It checks each mutation against the
ordered rules before recording its message. `check.sh` regenerates the files in a temporary
directory and compares them byte for byte with the committed copies.

From the repository root, with Perl:

```sh
perl system/test-runner/tests/vectors/encode.pl
sh system/test-runner/tests/vectors/check.sh
```

The refused vectors are counted below by the first check they fail.

| Declaration check | Vectors |
|---|---:|
| 1. File length | 1 |
| 2. Data profile | 16 |
| 3. Top-level value count | 2 |
| 4. Top-level map kind | 1 |
| 5. Declaration keys | 11 |
| 6. Declaration value kinds | 90 |
| 7. Limit keys and kinds | 38 |
| 8. Range and form | 38 |
| 9. Canonical bytes | 17 |

| Host paths check | Vectors |
|---|---:|
| 1. File length | 1 |
| 2. Header syntax | 5 |
| 3. Version | 1 |
| 4. Final NUL | 1 |
| 5. Absolute paths | 10 |
| 6. Path order | 2 |

| Report check | Vectors |
|---|---:|
| Header syntax or incomplete header | 30 |
| Unknown version | 3 |
| No time | 34 |
| Time goes back | 2 |
| Unknown event | 62 |
| Wrong fields | 142 |
| Malformed text | 9 |
| Event after the end | 2 |

The declaration vectors use the documented upper bound of `9223372036854775807`. OCaml `int`
cannot represent that value on the pinned platform. The report has no documented upper bound for
event numbers; the large event fixtures use the largest value the interface can express on that
platform. The trace vectors record the written events below, at and above the trace bounds,
including the explicit omission events above the bounds.
