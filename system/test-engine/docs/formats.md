# Formats

The three text formats of a [test run](runs.md): the result statement, which a test program
writes; the supervision record and the outcome record, which the library writes in the run
directory. Each is versioned in its first line. A reader reads the current version only.

## Conventions

- `LF` is the byte `0x0a` and `SP` the byte `0x20`. A line is the bytes before one `LF`.
- A decimal number is `0`, or a digit from `1` to `9` followed by digits: no sign, no leading
  zero, no space.
- A format has one encoding for one value: what a reader accepts is exactly what the writer
  writes. Nothing is trimmed, repaired or ignored.
- A message is given exactly. A reader makes its checks in the order written and reports the
  first that fails.

## Result statement

The file in which a test program [states its own class](runs.md#classification)
(TEST-ADR-0001). The program writes it at `../out/statement`, relative to its working directory.
Only a program whose [run](runs.md#the-test-run) says that it states its class is read.

```
statement   := "test-statement 1" LF "class" SP CLASS LF [ "reason" SP TEXT LF ]
CLASS       := "pass" | "failure" | "infrastructure-error" | "timeout"
TEXT        := one or more characters, in UTF-8, none of them a control character
```

- The statement has two lines, or three with a reason, and nothing else: no empty line, no
  carriage return, no byte after the last `LF`.
- A program never states `unavailable`: that class is decided before a run exists.
- The reason says in a few words why the run did not pass. A statement of `pass` has none.
- `TEXT` is well-formed UTF-8: no overlong form, no surrogate, nothing above U+10FFFF. A control
  character is a byte from `0x00` to `0x1f`, or `0x7f`.
- **A statement has at most 4,096 bytes**, which bounds the reason. A statement is read whole
  into memory and its reason is shown in a diagnostic: the bound is one page.

| Class | Exit status of the program |
|---|---|
| `pass` | `0` |
| `failure`, `infrastructure-error`, `timeout` | `1` |

A program that states its class exits with the status of the class that it stated. Any other
end, whatever the statement says, is [an infrastructure
error](runs.md#classification): another status, a signal, or the status of another class.

A program writes its statement last, and whole: under another name of `../out` that it then
renames to `statement`, or with one `write`. Nothing checks how it was written; a statement that
is absent or cut short when the program has ended is absent or malformed.

### Reading a statement

`Test_statement.parse` is given the bytes of the file. Its checks, in order:

| # | Check | Message when it fails |
|---|---|---|
| 1 | There are at most 4,096 bytes. | `longer than 4096 bytes` |
| 2 | There is a first line, and it starts with `test-statement` and one space. | `not a test statement` |
| 3 | The rest of the first line is a decimal number. | `not a test statement` |
| 4 | That number is `1`. | `unknown statement version V`, `V` being the rest of the first line |
| 5 | Bytes follow the first line. | `missing class` |
| 6 | They hold a second line. | `truncated` |
| 7 | The second line starts with `class` and one space. | `missing class` |
| 8 | The rest of the second line is one of the four classes. | `unknown class` |
| 9 | When bytes follow the second line, they hold a third line. | `truncated` |
| 10 | The third line starts with `reason` and one space. | `unexpected line` |
| 11 | The class is not `pass`. | `reason of a pass` |
| 12 | The rest of the third line is not empty. | `empty reason` |
| 13 | It is well-formed UTF-8. | `invalid UTF-8 in reason` |
| 14 | It holds no control character. | `control character in reason` |
| 15 | No byte follows the third line. | `trailing bytes` |

- No bytes at all fail check 2, and so does a file without any `LF`.
- A number of check 3 has any count of digits: `test-statement 10` fails check 4 with
  `unknown statement version 10`, and `test-statement 01` fails check 3.
- Checks 9 to 15 apply only when bytes follow the second line. Without any, the statement has no
  reason.

`Test_statement.print` writes the statement of a value. Every statement that `parse` accepts is
printed back to the same bytes, and every value that `print` accepts is parsed back to itself.

## Supervision record

`RUN/supervision`, which [the holder](runs.md#the-processes) writes once the supervisor exists
and before any test program starts. It lets a listing that shares nothing with the library find
the processes and the namespaces of a run while it lives, and lets the command, or the next
command on the work directory, [wait for the end](runs.md#waiting-for-the-supervisor) of a
supervisor that is not its child.

```
record := "test-supervision 1" LF
          "boot" SP BOOT LF
          "holder" SP PID LF
          "supervisor" SP PID SP START LF
          "pid-namespace" SP NUMBER LF
          "user-namespace" SP NUMBER LF
          "ipc-namespace" SP NUMBER LF
```

| Field | Value |
|---|---|
| `BOOT` | The 36 bytes of `/proc/sys/kernel/random/boot_id`, without its `LF`: lowercase hexadecimal digits and `-`. |
| `PID` | A decimal number from 1 to 4,194,304: a process, numbered as the command sees it. |
| `START` | A decimal number of at most 20 digits: field 22 of `/proc/PID/stat` for the supervisor, the time it started, in clock ticks since the boot. |
| `NUMBER` | A decimal number of at most 20 digits: the `N` of the text `pid:[N]`, `user:[N]` or `ipc:[N]` that `readlink` gives for `/proc/PID/ns/pid`, `/proc/PID/ns/user` and `/proc/PID/ns/ipc` of the supervisor. |

- The file exists, empty, before the holder exists; the holder writes the record with one
  `write` and never changes it. A record has at most 512 bytes.
- **A record is complete when it is exactly these seven lines.** A file that is empty, shorter or
  different is no record: [what it means](runs.md#waiting-for-the-supervisor) is that no test
  program started.
- A file whose first line is `test-supervision`, one space and a decimal number other than `1`
  is a record of another version. It is not read further, and nothing is removed on its word.
- Boot, process number and start time together name one process: after a reboot, or once the
  number names another process, the supervisor of the record no longer exists.
- A process is of the run when `readlink` of its `/proc/PID/ns/pid` or of its
  `/proc/PID/ns/user` gives the text of the record. The holder is in the user namespace and not
  in the process namespace; the supervisor and everything that the test program starts are in
  both, unless a program makes namespaces of its own inside them. The kernel gives a number
  again once its namespace has ended: a record names a namespace only while its run lives.

## Outcome record

`RUN/outcome`, in which the holder or the supervisor says how supervision ended. Only the
library reads it.

```
record  := "test-outcome 1" LF OUTCOME LF
OUTCOME := "exited" SP STATUS
         | "signaled" SP SIGNAL
         | "deadline"
         | "not-started" SP DIAGNOSTIC
         | "failed" SP DIAGNOSTIC
```

| Outcome | Written by | Says |
|---|---|---|
| `exited STATUS` | supervisor | The test program exited with that status, a decimal number from 0 to 255. |
| `signaled SIGNAL` | supervisor | A signal ended the test program: its number on the system, a decimal number from 1 to 64. |
| `deadline` | supervisor | The test program had not ended at [the deadline](runs.md#the-deadline). |
| `not-started DIAGNOSTIC` | supervisor | A call made for the test program before it was started failed. |
| `failed DIAGNOSTIC` | holder or supervisor | One of their own calls failed. |

- `DIAGNOSTIC` is the text of [a failed call](runs.md#failed-calls), on one line.
- The file exists, empty, before the holder exists. One process writes it, once, with one
  `write`: the holder when it fails before it lets the supervisor go on, the supervisor after
  that. A record has at most 8,192 bytes; a diagnostic that would pass the bound is cut at a
  character so that the record has at most 8,192.
- A file that is not exactly a record is no outcome: empty, cut short or of another version.

## Known-answer vectors

`tests/vectors/` holds the vectors of the result statement and the encoder that made them. The
encoder is independent of the library: it writes the bytes from this document and shares no code
with `src/`.

| File | Holds |
|---|---|
| `tests/vectors/statement-accepted.tsv` | One line for each statement that `parse` accepts. |
| `tests/vectors/statement-refused.tsv` | One line for each byte string that `parse` refuses. |
| `tests/vectors/encode.pl` | The independent encoder, which writes both files. |
| `tests/vectors/check.sh` | Writes both files again in a temporary directory and compares them with these. |

Both files are ASCII text, one vector on each line, fields separated by one tab, lines ended by
`LF`, no header line, no empty line, sorted by vector name, bytewise. A name is made of
lowercase letters, digits and `-`.

`statement-accepted.tsv`:

```
NAME TAB BYTES TAB CLASS TAB REASON
```

- `BYTES` is the statement in lowercase hexadecimal.
- `CLASS` is one of `pass`, `failure`, `infrastructure-error`, `timeout`.
- `REASON` is the reason in lowercase hexadecimal, or `-` for a statement without one.

`statement-refused.tsv`:

```
NAME TAB BYTES TAB MESSAGE
```

- `BYTES` is the byte string in lowercase hexadecimal, or `-` for no byte.
- `MESSAGE` is the message of `parse`, exactly.

The tests check, for each accepted vector, that `parse` gives the class and the reason and that
`print` gives `BYTES` back; and for each refused vector, that `parse` gives `MESSAGE`.

The vectors cover at least:

- each class, without a reason, and each class but `pass` with one;
- a statement of exactly 4,096 bytes, and one of 4,097;
- a reason of one character, and reasons with characters of two, three and four bytes;
- each message of the table, each by the smallest change to an accepted statement that gives
  it: among them a missing final `LF`, a carriage return before an `LF`, an empty line, a second
  space, a class in upper case, the class `unavailable`, a reason before the class, two reasons;
- for check 13: a lone continuation byte, a sequence cut short, an overlong form of `/`, a
  surrogate and a value above U+10FFFF;
- for check 14: `0x00`, `0x09`, `0x1b` and `0x7f` in a reason, and U+0080 accepted.

The supervision record and the outcome record have no vector: no program outside the library
writes them, and the [checks](runs.md#checks) read the supervision records of real runs.
