# Runner format vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors).
Rows are sorted by name. `-` stands for an empty byte string; other byte strings are in lowercase
hexadecimal. A refused row gives the exact UTF-8 message of its first failed check.

| Files | Accepted | Refused | Accepted rows record |
|---|---:|---:|---|
| `declaration-accepted.tsv`, `declaration-refused.tsv` | 8 | 219 | The bytes of the declaration |
| `host-paths-accepted.tsv`, `host-paths-refused.tsv` | 8 | 23 | The bytes and path count |
| `report-accepted.tsv`, `report-refused.tsv` | 147 | 338 | The bytes, event count and finished flag |

The host paths are a binary format: `host-paths-accepted.tsv` and `host-paths-refused.tsv` are
made by an encoder that shares no code with the runner,
[`test-testkit/src/vectors/vectors_host_paths.ml`](../../../test-testkit/src/vectors/vectors_host_paths.ml),
whose table at its head states what each vector is made of.
[`checks vectors`](../../../test-testkit/docs/checks.md#vectors) makes both files again and
compares them byte for byte with the committed copies. A vector is added or changed in that
table; the case then fails, and the file that the encoder made is in the directory of the case
under `WORK`, to review and to commit.

```sh
"$CHECKS" vectors /absolute/path/to/cas-test-tool "$PWD/system" "$WORK"
```

The declarations and the reports are text formats, and their four files are data without an
encoder: a vector of a text format is its own oracle. A new one is written by hand, its bytes
in lowercase hexadecimal, at its place in the order of the names, with its message or its
counts taken from the [format document](../../docs/formats.md#known-answer-vectors) and the
common language reference, and reviewed against them. The tables of counts are updated with
it.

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
