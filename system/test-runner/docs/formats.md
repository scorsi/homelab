# Formats

The formats that the [runner](runner.md) reads and writes: the declaration of a run and the host
paths, which it is given; the report, which it writes. Each has one encoding for one value.

The conventions are those of the [formats of `test-engine`](../../test-engine/docs/formats.md):
`LF`, `SP`, decimal numbers without sign or leading zero, checks made in the order written, the
first failure reported, messages given exactly. `NUL` is the byte `0x00`.

**A number is at most 4,611,686,018,427,387,903** (2^62 − 1), in every format of this document:
an integer of the declaration, a time and a `NUMBER` of the report. It is the largest that the
interfaces of the product hold, each count, size and time being an OCaml `int`. The number of a
version line is the one exception: it is compared as the digits that it is written with, of any
count.

## Names

| Name | Is |
|---|---|
| a **name** | A lowercase letter, then lowercase letters, digits and `-`: 1 to 64 bytes. |
| an **environment name** | A name other than `log` and `clock`. |
| a **namespace name** | Two or more parts separated by `.`, each a name: at most 255 bytes. |
| an **environment path** | One or more components separated by `/`, or `.` alone. A component has 1 to 255 bytes, none of them `NUL` or `/`, and is neither `.` nor `..`. The path is valid UTF-8 of at most 4,000 bytes. |

`.` is the root of an environment. A path never starts or ends with `/`.

## Declaration of a run

`../in/declaration.sexp`: what the runner runs. It is a data file of the common language
(SEXP-LANG-ADR-0001), never evaluated: **one map, in its [canonical
printing](../../../foundation/sexp-lang/docs/language.md#canonical-printing-of-data), on one
line ended by `LF`**. Whoever prepares a run writes it; its bytes are an input of the run like
any other, and so belong to what the key of the run covers.

```
{:backend "BACKEND" :environments ["NAME" …] :grace-ms N :limits {:depth N :memory-bytes N
:processor-ms N} :namespace "NAMESPACE" :scenario "PROJECT:SCENARIO" :soft-deadline-ms N
:test "TEST"}
```

shown here on three lines. The keys are in this order, which is the canonical order.

| Key | Value | Is |
|---|---|---|
| `:backend` | a string, a name | The [backend](backends.md) that provides the environments. |
| `:environments` | a vector of strings, environment names, strictly ascending bytewise | The environments of the scenario. |
| `:grace-ms` | an integer from 1 | The grace period, in milliseconds. |
| `:limits` | a map of exactly three keys | The limits of the evaluation. |
| `:limits` `:depth` | an integer from 1 to 10,000 | Its depth. |
| `:limits` `:memory-bytes` | an integer from 1 | Its memory, in bytes. |
| `:limits` `:processor-ms` | an integer from 1 | Its processor time, in milliseconds. |
| `:namespace` | a string, a namespace name | The scenario namespace. |
| `:scenario` | a string, two names separated by `:` | The label of the scenario. The runner only reports it. |
| `:soft-deadline-ms` | an integer from 1 | The soft deadline, in milliseconds. |
| `:test` | a string of 1 to 255 bytes | The name of the test in the namespace. |

- An integer is at most 4,611,686,018,427,387,903; a larger one is out of its range (check 8).
  A number that is a ratio or a double is no integer. A ratio that the reader reduces to an
  integer, as `2/2`, is an integer that was not written in its canonical form (check 9).
- The declaration holds no path of the host, no reference and no content: the files of an
  environment are [where the runner finds them](runner.md#inputs), and the paths to hide are in
  [their own file](#host-paths).
- The file has at most 65,536 bytes.

`Test_declaration.read` is given the bytes. Its checks, in order:

| # | Check | Message |
|---|---|---|
| 1 | There are at most 65,536 bytes. | `longer than 65536 bytes` |
| 2 | The data profile reads the bytes. | `SOURCE:LINE:COLUMN: MESSAGE`, the reader's refusal, `SOURCE` being `declaration.sexp` |
| 3 | They hold exactly one value. | `expected one value, found N` |
| 4 | The value is a map. | `expected a map` |
| 5 | The map has exactly the eight keys. | `missing key KEY`, for the first absent in the order above; then `unknown key KEY`, for the first other key in canonical order |
| 6 | Each value is of its kind, in the order of the table. | `KEY: expected WHAT`, `WHAT` being `a string`, `a vector of strings`, `an integer` or `a map` |
| 7 | `:limits` has exactly its three keys, each an integer. | as checks 5 and 6, the key written `:limits :depth` |
| 8 | Each value is in its range or of its form, in the order of the table. | `KEY: MESSAGE`, see below |
| 9 | The bytes are the canonical printing of the value, with its `LF`. | `not in canonical form` |

`KEY` is the keyword as written; an extra key that is no keyword is written in its canonical
printing, as `unknown key "a"`. For `:environments`, every element is checked to be an
environment name, in order, before the order of any is looked at. The messages of check 8:

| Case | `MESSAGE` |
|---|---|
| a string that is not a name, an environment name, a namespace name, a label or a test name | `"TEXT" is not a name`, `"TEXT" is not an environment name`, `"TEXT" is not a namespace name`, `"TEXT" is not a label`, `not a test name` |
| environment names that are not strictly ascending | `"TEXT" is out of order` for the first that does not follow its predecessor, a repeated one included |
| an integer out of its range | `N is out of range` |

`"TEXT"` is the string in its canonical printing. `Test_declaration.print` writes the bytes of
a value; what `read` accepts is printed back to the same bytes.

## Host paths

`../in/host-paths`: the paths of the host that [what is tested must not
see](backends.md#hidden-host-paths) (TEST-ADR-0001, "Host paths"). They depend on where a
command runs, so **they are not in the declaration and enter no key**: whoever prepares a run
leaves this file out of what it keys.

```
file := "test-host-paths 1" LF { PATH NUL }
```

- A `PATH` is absolute: `/` followed by components separated by `/`. A component has 1 to 255
  bytes, none of them `NUL` or `/`, and is neither `.` nor `..`. `/` alone is no path, and a
  path does not end with `/`. A path has at most 4,095 bytes, of any value but `NUL`. **No
  bytes before a `NUL` are a path too, and no absolute one**: a `NUL` that follows the first
  line or another `NUL` fails check 5.
- The paths are strictly ascending, bytewise. There may be none.
- The file has at most 1,048,576 bytes.

`Test_declaration.read_host_paths`, in order:

| # | Check | Message |
|---|---|---|
| 1 | There are at most 1,048,576 bytes. | `longer than 1048576 bytes` |
| 2 | The first line is `test-host-paths` and one space, then a decimal number. | `not a list of host paths` |
| 3 | That number is `1`. | `unknown host paths version V` |
| 4 | The bytes after the first line are empty or end with `NUL`. | `truncated` |
| 5 | Each path is one: every path of the file, in order, before check 6 looks at any. | `path N is not an absolute path`, `N` counting from 1 |
| 6 | Each path follows its predecessor. | `path N is out of order` |

## Report

`../out/report`: what happened in a run, **written as it happens**. The runner appends each
event with one `write` when the event occurs, so that the file holds what ran when the runner
dies. Anyone reads it: the format is for the test command, for a person and for a harness that
shares nothing with the product.

```
report := "test-report 1" LF { event }
event  := TIME SP NAME { SP FIELD } LF
```

- `TIME` is a decimal number: the milliseconds between the [start of the runner's
  clock](runner.md#deadlines) and the event. It never decreases from one event to the next.
- `NAME` says which event it is. Its fields are fixed in count and in kind by the table below.
- **Exactly one space separates two fields**, and no space follows the last. A field that starts
  with `"` goes on to the `"` that closes it, and from there to the next space or to the end
  of the line; one that is not closed goes on to the end of the line. **Inside it a `\` and
  the character after it are read together**: the `"` of `\"` closes nothing, and the `"` that
  follows `\\` does. Any other field ends at the next space.

A field is one of:

| Kind | Is written |
|---|---|
| `NUMBER` | A decimal number. |
| `WORD` | One of the words that the table lists for the field. |
| `KEYWORD` | A keyword of the language in its canonical printing: `:type`, `:test/failure`. A part of its name that starts or ends with `.`, or that holds `..` anywhere, makes it none, as in the language. |
| `TEXT` | A string in the canonical printing of the language: between `"`, with `\"`, `\\`, `\n`, `\t`, `\r`, and `\u00xx` for the other control characters. |
| `PLACE` | A `TEXT` that holds `SOURCE:LINE:COLUMN`, or the word `-` for no location. |

- **A text is cut at 4,096 bytes**: one that is longer is written as its longest prefix of whole
  characters that has at most 4,093 bytes, followed by `…` (U+2026). The bound is counted before
  escaping. It keeps a line that a person reads within reach, and an event within one `write`.
- **A `TEXT` is valid UTF-8.** What the system or a backend gives that is not, a path in a
  diagnostic for example, is written with each of its bytes above `0x7f` replaced by `?`.
- The bytes of a line hold no `LF` but the last: a line feed of a text is written `\n`, and an
  event is one line, whatever it reports.
- **A place is split from its end**: `COLUMN` is what follows the last `:` of the text, `LINE`
  what lies between the two last, and `SOURCE` everything before, which is not empty and may
  hold a `:`. `LINE` and `COLUMN` are decimal numbers from 1.
- **A place keeps its line and its column when it is cut**: one whose text would have more than
  4,096 bytes is written with the longest prefix of whole characters of `SOURCE` for which
  the prefix, `…`, `:LINE:COLUMN` have together at most 4,096 bytes. A reader gives that source
  with its `…`.
- A text that holds a value of the language, the data of an error or an argument vector, holds
  its canonical printing on one line, without the line feed that ends a printed file.

### Events

| Event | Fields | Says |
|---|---|---|
| `start` | `TEXT` scenario, `TEXT` namespace, `TEXT` test, `TEXT` backend | The declaration was read. |
| `refused` | `TEXT` | The run was [refused before the test](runner.md#before-the-test) was called. |
| `called` | | The procedure is called: what precedes it is loading. |
| `step-begin` | `TEXT` name | A [step](native-interface.md#steps) begins. |
| `step-end` | `TEXT` name, `WORD` `returned` or `raised` | The innermost step ends. |
| `log` | `TEXT` | The procedure logged a message. |
| `operation` | `NUMBER` ordinal, then by operation, see below | An operation that reaches an environment or waits begins. |
| `done` | `NUMBER` ordinal, then by outcome, see below | That operation ended. |
| `soft-deadline` | | The soft deadline was reached. **Every event after it is of the grace period.** |
| `returned` | | The procedure returned. |
| `error` | `KEYWORD` category, `TEXT` message, `TEXT` data, `PLACE` | The procedure ended on this error, which no `try` caught. |
| `frame` | `WORD` `call` or `expansion`, `TEXT` label, `PLACE` site | One frame of the trace of the error or cause above, innermost first. |
| `frames-omitted` | `NUMBER` | The trace has that many frames more, which were not written. |
| `cause` | `KEYWORD` category, `TEXT` message, `TEXT` data, `PLACE` | The cause of the error or cause above; its frames follow. |
| `causes-omitted` | `NUMBER` | The error has that many causes more, which were not written. |
| `limit` | `WORD` `time`, `memory`, `depth` or `grace` | The evaluation exhausted a limit. |
| `lost` | `TEXT` environment, `NUMBER` start, `TEXT` diagnostic | An environment was [lost](backends.md#failures). |
| `defect` | `TEXT` | A native or the runner failed in a way that is not the procedure's. |
| `end` | `WORD` `pass`, `failure`, `infrastructure-error` or `timeout` | The class that the runner states. It is the last event. |

- The `TEXT` data of an error is the canonical printing of its data map.
- **How many frames and causes are written is the [runner's](runner.md#classes) to bound**, not
  the format's: `Test_report` writes and reads each event alone.
- The ordinal of an operation counts the `operation` events from 1.
- **A start number is the runner's**: it counts, from 1 and whatever their names, the starts
  that gave an environment, each `done … started`. `NAME` and that number name one started
  environment. A `start` that raises takes no number. It is not the number under which a
  backend may keep the environment.

The fields of `operation` after the ordinal:

| Operation | Fields |
|---|---|
| `start` | `WORD` `start`, `TEXT` environment |
| `run` | `WORD` `run`, `TEXT` environment, `NUMBER` start, `TEXT` the argument vector in its canonical printing |
| `read-file`, `read-bytes` | the `WORD`, `TEXT` environment, `NUMBER` start, `TEXT` path |
| `end` | `WORD` `end`, `TEXT` environment, `NUMBER` start |
| `sleep` | `WORD` `sleep`, `NUMBER` milliseconds |

The fields of `done` after the ordinal:

| Outcome | Fields | For |
|---|---|---|
| `started` | `WORD`, `NUMBER` start | a `start` that gave an environment |
| `exited` | `WORD`, `NUMBER` status, then four `NUMBER`: offset and length in the standard output file of the environment, offset and length in its standard error file | a `run` whose command exited |
| `signaled` | `WORD`, `NUMBER` signal, then the same four | a `run` whose command a signal ended |
| `ok` | `WORD`, `NUMBER` bytes | a `read-file` or `read-bytes`, with the size of the file |
| `ok` | `WORD` | an `end` or a `sleep` |
| `error` | `WORD`, `KEYWORD` category, `TEXT` message | an operation that raised an ordinary error, the `:test/not-text` of a `read-file` included |
| `interrupted` | `WORD` | an operation that the soft deadline ended |
| `lost` | `WORD` | an operation whose environment was lost; a `lost` event follows |

- The `lost` event of a `start` that was lost has the number that the start would have been
  given.
- **An operation that a defect or a limit ends has no `done`**: the `defect` or the `limit`
  event follows its `operation`.

### Reading a report

A report is cut wherever its writer died. `Test_report.read`:

1. The first line must be whole: `test-report`, one space and a decimal number, else
   `not a test report`; the number `1`, else `unknown report version V`, `V` as it is written.
2. Bytes after the last `LF` are an event that was being written: they are dropped.
3. Each line is an event of the tables: else `line N: MESSAGE`, `N` counting the lines of the
   file from 1, the first being the version line.
4. No event follows an `end`: else `line N: event after the end`. A line that follows an `end`
   and is no event has the message of step 3.

The messages of step 3, by the first that applies to the line:

| `MESSAGE` | When |
|---|---|
| `no time` | the line does not start with a decimal number, at most the largest, and one space |
| `time goes back` | the time is below that of the line before |
| `unknown event` | the name is not one of the table |
| `wrong fields` | the fields are not those of the event: their count; a word that is not one of the field; a number that is no decimal number or is above the largest; a keyword that is not one; a field of a text or of a place that does not start with `"` and is not the `-` of a place; a place whose text does not end with `:LINE:COLUMN`; a space too many, which makes an empty field |
| `malformed text` | a field that starts with `"`, where a text is expected, is not a string as the language prints it, alone in its field, or holds more than 4,096 bytes |

`wrong fields` comes before `malformed text` wherever in the line each is found: `log a` and
`log "a" "b` are wrong fields, `log "a"b` and `log "a` are malformed texts. **A place is judged
as a text first**: one that starts with `"` and is malformed, or too long, is a malformed text,
whatever it ends with; its line and its column are looked at only in a text that is well formed.

The result is the events, and whether the report is **finished**: its last event is `end`. An
unfinished report is what a runner that was killed leaves; it is not an error.

The reader checks each line alone. It does not check that events follow one another as a runner
writes them. So a `done … ok` is read with a count of bytes and without one, whatever its
operation was: which of the two an operation writes is the table's, not the reader's.

### Streams of an environment

The standard output and the standard error of every command of an environment named `NAME`,
whichever start it ran in, are appended to two result files, by the backend, as it receives
them from the command:

| File | Holds |
|---|---|
| `../out/environment-NAME.stdout` | The standard output of each command, one after the other, with nothing between. |
| `../out/environment-NAME.stderr` | The same for standard error. |

The bytes of one command are those from the offset, for the length, that its `done` event gives.
The bytes of a command that had not ended when the runner died are those after the last range
that the report gives: what the backend had copied by then. No command can read these files or
change them: [it holds no descriptor of them](backends.md#run).

## Known-answer vectors

`tests/vectors/` holds the vectors. Those of the host paths, a binary format, are made by an
encoder that shares no code with `src/` and writes the bytes from this document,
[`test-testkit/src/vectors/vectors_host_paths.ml`](../../test-testkit/src/vectors/vectors_host_paths.ml).
Those of the declaration and of the report, text formats, are reviewed data with no encoder: a
new one is written by hand and reviewed against this document.
The files have the form of the [vectors of
`test-engine`](../../test-engine/docs/formats.md#known-answer-vectors): one vector on each line,
fields separated by one tab, sorted by name, bytes in lowercase hexadecimal, `-` for none.
A message is written as the function gives it, in UTF-8: it holds no tab and no line feed.

| File | Line | Checked |
|---|---|---|
| `declaration-accepted.tsv` | `NAME TAB BYTES` | `read` accepts the bytes and `print` gives them back. |
| `declaration-refused.tsv` | `NAME TAB BYTES TAB MESSAGE` | `read` gives the message. |
| `host-paths-accepted.tsv` | `NAME TAB BYTES TAB COUNT` | `read_host_paths` gives that many paths and `print_host_paths` gives the bytes back. |
| `host-paths-refused.tsv` | `NAME TAB BYTES TAB MESSAGE` | `read_host_paths` gives the message. |
| `report-accepted.tsv` | `NAME TAB BYTES TAB COUNT TAB FINISHED` | `Test_report.read` gives that many events, and `finished` or `unfinished`; `Test_report.print` of those events gives the bytes back, up to the last `LF`. |
| `report-refused.tsv` | `NAME TAB BYTES TAB MESSAGE` | `Test_report.read` gives the message. |

They cover at least:

- declarations: no environment, one and several; each message of the tables, each by the
  smallest change to an accepted declaration; among them a comment, two spaces, a missing `LF`,
  keys out of order, a ratio and a double for an integer, `2/2`, the environment names `log`
  and `clock`, a repeated environment, a ninth key that is a keyword and one that is a string;
  each integer at 4,611,686,018,427,387,903, accepted, and at one more, out of range;
- host paths: none, one, several; each message; a path with a byte above `0x7f`; a relative
  path, an empty path, `/`, a final `/`, a `..`, a repeated path, a missing final `NUL`;
- reports: each event of the tables and each form of `operation` and `done`; a text with each
  escape; a text of exactly 4,096 bytes, and the cut of one of 4,097 that ends inside a
  character of several bytes; a place whose source holds a `:`, one of exactly 4,096 bytes, a
  line or a column that is `0`; a time and a number at the largest, and at one more; a report
  cut after each byte of a short report; each message, `wrong fields` and `malformed text` on
  one line among them.
