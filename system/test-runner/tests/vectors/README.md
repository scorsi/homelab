# Runner format vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors).
Rows are sorted by name. `-` stands for an empty byte string; other byte strings are in lowercase
hexadecimal. A refused row gives the exact UTF-8 message of its first failed check.

| Files | Accepted | Refused | Accepted rows record |
|---|---:|---:|---|
| `declaration-accepted.tsv`, `declaration-refused.tsv` | 8 | 219 | The bytes of the declaration |
| `host-paths-accepted.tsv`, `host-paths-refused.tsv` | 8 | 23 | The bytes and path count |
| `report-accepted.tsv`, `report-refused.tsv` | 147 | 338 | The bytes, event count and finished flag |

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
| 5. Declaration keys | 12 |
| 6. Declaration value kinds | 90 |
| 7. Limit keys and kinds | 38 |
| 8. Range and form | 42 |
| 9. Canonical bytes | 17 |

| Host paths check | Vectors |
|---|---:|
| 1. File length | 1 |
| 2. Header syntax | 5 |
| 3. Version | 3 |
| 4. Final NUL | 1 |
| 5. Absolute paths | 11 |
| 6. Path order | 2 |

| Report check | Vectors |
|---|---:|
| Header syntax or incomplete header | 30 |
| Unknown version | 4 |
| No time | 35 |
| Time goes back | 2 |
| Unknown event | 62 |
| Wrong fields | 188 |
| Malformed text | 12 |
| Event after the end | 2 |

The numerical boundary is `4611686018427387903`, except for declaration depth (at most `10000`)
and version digits, which have no numerical bound. The report covers the bound and one above
it for time, each numeric event field and both place coordinates. Its place fixtures include a
source with colons and exercise truncation with and without a multibyte character at the cut.
Trace fixtures cover explicit omission events and reports that exceed the runner's trace bounds.
