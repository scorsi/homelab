# build-testkit

The compiled tooling of the build product that exists for tests: one relocatable program, the
witness, which the scenario [`distribution`](../build-systemtest/README.md#distribution) places
in an environment and runs. A second program, the
[inspector](#the-inspector), is what the scenario examines files with.

The project is the testkit of the product `build` (TEST-ADR-0001, "Projects of tests"), in
`system/` with the rest of the product. It is never installed and has no package. This document
says what the project holds and what its program does, for whoever changes it and for whoever
tests it.

## The target

| | |
|---|---|
| Label | `build-testkit:witness` |
| Rule | `ocaml-binary`, of `build.ocaml` |
| Output | `witness`, with `:distribution :relocatable` |
| Source | `src/witness.ml`, one file |
| Links | nothing: no library of the workspace, no toolchain library but the standard one, no C stub |
| Export | `^{:export :product}`: `build-systemtest`, of the same product, names it in a content |

The target exports the five files of a [relocatable
distribution](../build-engine/docs/rules.md#ocaml-archives-links-and-tests), which a content of
an environment places by their names:

| Artifact | Is | Executable |
|---|---|---|
| `witness` | The launcher, a script of `/bin/sh`: the one file that is started. | yes |
| `witness-real` | The program. | no |
| `ld-linux-x86-64.so.2` | The loader. | yes |
| `libc.so.6`, `libm.so.6` | The two libraries of the pinned toolchain. | no |

`witness` is the only artifact of the kind `executable`.

## The witness

```
witness [ARGUMENT...]
```

It prints, on standard output, how it was started, and exits with status 0:

```
argv0: PATH
argument 1: "TEXT"
argument 2: "TEXT"
```

- **`PATH` is the path that the launcher was started by**, byte for byte: relative when it was
  started by a relative path, with no directory resolved. It is written as it is, then a line
  feed.
- **One line for each argument, in order**, numbered from 1, the argument as OCaml's `%S`
  prints it: between `"`, with `\"`, `\\`, `\n`, `\t` and the like for what would not show.
  Without argument there is the first line only.
- It writes nothing on standard error and reads nothing.
- **It depends on `libc.so.6` and on `libm.so.6`**, and on no other library: the scenario sees
  both initialised. Whoever writes it makes sure of the second, with a call of a function of
  that library if the link of the pinned OCaml would otherwise leave it out.

Started with the arguments `two words` and an empty one, by the path `moved bundle :;/witness`:

```
argv0: moved bundle :;/witness
argument 1: "two words"
argument 2: ""
```

**The launcher** is the engine's, not this project's. Its expected behavior is:

| Case | What is seen |
|---|---|
| the five files lie in one directory, wherever it is | the program runs, with the bundled loader and libraries: with `LD_DEBUG=libs` in its environment, standard error has `calling init: DIR/libc.so.6` and `calling init: DIR/libm.so.6`, `DIR` being the absolute path of that directory |
| `libm.so.6` is not beside it | exit status 1; standard output empty; standard error is the one line `PATH: missing distribution file: libm.so.6`, `PATH` as the launcher was started; the program is not started |

## Where the source comes from

`src/witness.ml` grew out of the former `distribution` acceptance case's argument check and
now prints every argument. The `ocaml-native` acceptance case still uses its own fixture, with
its `ABI …; clock …` line, libraries, C stub and the store's archive.

[`build-systemtest:distribution`](../build-systemtest/README.md#distribution) runs, builds and
inspects the witness, and checks the status and streams of the incomplete bundle. The
`witness-starts` test of `build-systemtest:witness-starts` checks the launcher's first line,
both invocation paths, argument vectors, status, streams and loader diagnostics.
One check is not a scenario's, since a scenario cannot observe which programs the launcher
starts: when `libm.so.6` is missing, the trace of the calls that execute a program shows only
the launcher. The case `distribution` of [`checks
acceptance`](../test-testkit/docs/checks.md#acceptance) makes it.

## The inspector

This section says what the program does, for whoever changes it and for whoever tests it.

| | |
|---|---|
| Label | `build-testkit:inspector` |
| Rule | `ocaml-binary`, output `inspector`, with `:distribution :relocatable` |
| Source | `src/inspector.ml`, the command line, and one file for each family of verbs in `src/inspector/`; with the standard library, and the `unix` library of the toolchain for the one verb that starts a program, `vectors`: the standard library starts one only through `/bin/sh` |
| Export | `^{:export :product}` |

It is what an environment lacks to look at bytes: `/bin/sh` compares no binary file, reads no
ELF header and finds no string in one. **It says what it sees and judges nothing**: the test
asserts on its standard output. The inspector reads the ELF headers for `distribution-builds`.
The [`build-systemtest:inspector`](../build-systemtest/README.md#inspector) scenario exercises
it on [committed byte fixtures](tests/inspector/README.md).

```
inspector same FILE FILE
inspector elf FILE
inspector find NEEDLE... -- FILE...
```

| Command | Standard output |
|---|---|
| `same` | `same`, or `differ at OFFSET`, the offset in decimal of the first byte that differs, or of the end of the shorter file |
| `elf` | six lines: `class ELF64 little-endian x86-64`; `dynamic-dependencies N`, the count of `DT_NEEDED`; `interpreter present` or `absent`, for `PT_INTERP`; `rpath present` or `absent`, for `DT_RPATH`; `runpath present` or `absent`, for `DT_RUNPATH`; `symbol-table present` or `absent`, for a section `SHT_SYMTAB` |
| `find` | one line `FILE: NEEDLE at OFFSET` for the first place of each needle in each file, in the order of the files then of the needles; nothing when none is found. A needle is the bytes of its argument, and is not empty |

- The exit status is 0 when it could look, whatever it saw. It is 2 for a command line that is
  none of the verbs, with one line for each verb on standard error, **in the order in which
  this document has them**: `same`, `elf`, `find`, `index-entry`, `action`,
  `reencode-action`, `vectors`, `data`, `definitions`, `summary`, `bundle`, `report`. A verb
  that is not written yet has no line, and takes its place when it comes.
- A file that cannot be read is exit status 1 and `inspector: PATH: MESSAGE` on standard error,
  with the system's message. For `elf`, a file that is no ELF64, little-endian, of version 1,
  for x86-64, with program and section headers, or whose headers lead outside the file, is
  exit status 1 and `inspector: PATH: not a 64-bit x86-64 ELF file` or
  `inspector: PATH: truncated ELF structure`.
  - **A header table at offset zero, or with no entry, is absent.** Extended numbering is
    not read, so a file whose `e_shnum` is zero is refused as not a 64-bit x86-64 ELF file.
  - **The bytes of every segment but `PT_NULL`, and of every section but `SHT_NULL` and
    `SHT_NOBITS`, must lie within the file**, or it is a truncated ELF structure. A segment
    or a section of size zero may start at the end of the file, not beyond it.
  - A dynamic segment whose size is not a multiple of 16 is a truncated ELF structure; its
    records after `DT_NULL` are not read.
- It reads a file whole: the files of a distribution are a few megabytes.

### What the engine wrote, read a second time

The inspector is also where the formats of the engine are read **by a second hand**: from
[`formats.md`](../build-engine/docs/formats.md), with no source of the engine and no library
of the workspace. A scenario asks it what a file of the engine holds, and never asks the
engine. The first verb is below; the others have their sections after it.

```
inspector index-entry FILE
```

`FILE` is an [entry of the action index](../build-engine/docs/formats.md#index-entry),
`INDEX/entries/HH/KEY`. Standard output:

```
key HEX
output NAME executable|plain REF
checksum HEX
```

- `HEX` is the key of the entry, 64 lowercase hexadecimal digits. There is one `output` line
  for each result, in the order of the entry; `REF` is the reference in its text form,
  `KIND,SIZE,b3:HEX`, which the store's test tool takes. `KIND` is `blob`, `tree` or `node`:
  the format gives a result any reference, and the inspector prints the three.
- `NAME` is written as it is.
- **An entry that is not one is exit status 1**, `inspector: FILE: ` and the first of:
  - `not an index entry`: a file shorter than the six bytes of the header, or with another
    header; a name that is not UTF-8, or that holds a space or a line feed, which no rule
    gives an output; an executable byte that is neither 0 nor 1;
  - `truncated index entry`: a field that goes beyond the end of the file;
  - `unused bytes`, after the checksum;
  - `outputs out of order`: the names are not strictly increasing;
  - `invalid reference`: a kind that is none of the three, or an algorithm that is not
    BLAKE3.
- **The checksum is printed and not checked**: the inspector has no hash of its own, and the
  engine refuses an entry whose checksum differs, which a case shows.
- It does not look at the name of `FILE`: that the key is the name is the test's to compare.

### An action, and the known-answer table

```
inspector action FILE
inspector reencode-action FILE TO
inspector vectors CAS-TEST-TOOL FIXTURES
```

**`action`** reads an [action](../build-engine/docs/formats.md#action), as `plan
--emit-actions` writes it, and prints every field, one thing a line:

```
toolchain "NAME"
toolchain-identity HEX
runner blob,SIZE,b3:HEX
platform "NAME"
policy local scratch-root "PATH"
steps N
step I program launcher|produced|mounted ["TEXT"...]
step I cwd "PATH"
step I stdin null|file ["PATH"]
step I stdout "PATH"
step I stderr "PATH"
step I argv N
step I arg J atoms N
step I arg J atom literal|mount|output "TEXT"
environment N
variable "NAME" "VALUE"
inputs N
inputs file "PATH" executable 0|1 ref blob,SIZE,b3:HEX
consumed N
consumed file "PATH" executable 0|1 ref blob,SIZE,b3:HEX
outputs N
output "NAME" kind KIND ["TEXT"...] role "ROLE" abi "ABI"|absent executable 0|1 source SOURCE
```

- `SOURCE` is `file "PATH"`, `stdout N` or `stderr N`.

- `I` and `J` count from 0. `KIND` is `executable`, `static-archive`, `log` or `opaque`. A
  text is between `"`, with `\"`, `\\`, and `\xHH` for every byte that is not printable
  ASCII.
- **It refuses**, with the status 1 and `inspector: FILE: ` before the reason, what the
  format refuses: `expected Action v2 header`; `truncated`, with what was being read;
  `trailing bytes`; an unknown tag, named by its field, as `unknown argument atom tag`;
  `empty step list`; `environment not strictly sorted by name`; `inputs not strictly sorted
  by path`, and the same for `consumed`; `unknown executable flag`; and a path that the
  format does not take.
- **It prints no key**: the key is the hash of `homelab-build-action-key`, a NUL byte and the
  bytes of the file, which a test asks of the store's test tool.
- **Where the Perl decoder said more, this document is followed**: no value after `unknown
  argument atom tag`; no `offset N:` before a reason; no first line `action "FILE"`; and a
  scratch root that the format does not take is `invalid scratch root path`.
- A file that is shorter than the header is `truncated action header`. A path with a NUL
  byte is refused. `\xHH` has its two digits in lowercase.
- **The rules between fields are checked after `trailing bytes`**, with these reasons, `P`
  being a path: `path collision at "P"`; `duplicate output path "P"`; `output step index
  out of range`; `program does not name an executable mount`; `produced program names a
  mount`; `no earlier step for "P"`; `argument names an undeclared mount "P"`.

**`reencode-action`** writes to `TO`, a new file, the bytes that the fields of `FILE` encode
to: for an action that the engine wrote they are its bytes. It is how a test shows that
nothing of an action is outside what the inspector read. A `TO` that exists is refused;
nothing is created when `FILE` is refused; a `TO` that could not be written whole is
removed.

**`vectors`** prints the [known-answer
table](../build-engine/docs/formats.md#known-answer-vectors) of the fixture workspace
`FIXTURES`, `system/build-engine/tests/vectors/`: one line for each
vector, with its variant, its label, its action, the bytes in hexadecimal and the key,
separated by tabs, as `expected.tsv` has them. It encodes the actions from the format
document and from a table of its own, which says for each variant what the fixture declares;
it reads the files of the fixture for their bytes alone, and asks `CAS-TEST-TOOL` for every
hash. It takes the place of `encode.pl`.

- The comparison of two plans that `decode.pl` had, `compare`, is not taken over: no test
  used it but its own.
- **`vectors` prints the whole table or nothing**, and not the identity of the toolchain.
  `CAS-TEST-TOOL` without a `/` is a file of the working directory. A hash that the tool
  did not give is `inspector: CAS-TEST-TOOL: hash-blob failed`.
- **`vectors` encodes with the encoder of `reencode-action`**: a misreading of the format
  would be in the three verbs at once. What would show it is outside them: `expected.tsv`,
  which was written before them, and the actions that the engine writes, which the
  scenario [`vectors`](../build-systemtest/docs/cases.md#vectors) reads with `action`.
- No case has a valid action of several steps, nor a produced program other than in the
  refusals.

### What `describe` printed, and where a module defines

```
inspector data FILE
inspector definitions FILE
```

**`data`** reads a file of data forms of the common language, one map a line, as
[`describe`](../build-cli/docs/cli.md) prints them, and prints one line for each value that
is no collection: the number of its line, the path to it, and the value as it is written,
separated by tabs.

```
1	:namespace	"build.native"
1	:natives/[0]/:arities/[0]	1
1	:natives/[0]/:name	"c-test"
```

- **A path** is the keys and the positions from the map down, joined by `/`: a key as
  written; `[N]` in a vector and `(N)` in a list, from 0. An empty collection has one line,
  whose value is `[]`, `()` or `{}`.
- **A value is the token as written**: a string with its quotes, a keyword with its colon, a
  number, a symbol. Nothing is read further.
- The lines of one map are in the order of its text.
- **It refuses**, with the status 1 and `inspector: FILE:LINE: `: `not a map`; `keys out of
  order`, for a key that is no keyword or that is not above the one before it, bytewise:
  the description is canonical, and a test need not sort it; `unreadable form`; `no line
  feed at the end`.
- **Every map is held to that order, at every depth**; a key that comes twice is out of
  order.
- **`unreadable form`** is a map with an odd count of entries; a bracket or a string that is
  not closed; text after the map; a form that starts with `#`, a set included, or with `'`;
  one of `^`, `@`, `~`, `\` or `;` outside a string; bytes that are not UTF-8.
- The lines are read in order, and the first that is wrong is the one reported: **nothing is
  printed on standard output when one is refused**. A last line without its line feed is
  reported so, and not read.
- An empty file prints nothing, with the status 0. A line that is `{}` prints its number, an
  empty path and `{}`.
- Commas, tabs and carriage returns between forms are space. A tab inside a string is
  printed as it is written: a test that cuts a line at its tabs writes no such string.

**`definitions`** reads a source module of the common language and prints, for each public
definition at its top level, in the order of the file, its name, the line and the column of
the name, from 1, separated by tabs.

- A definition is a form `(def …)`, `(defn …)` or `(defmacro …)`; the name is what follows
  the metadata, if any. One whose metadata has `:private`, as `^:private` or as `:private
  true` in a map, is not printed.
- It reads tokens and not the language: a comment and a string hide what they hold, and
  nothing is evaluated.
- **Those three words and no other, directly at the top level**: a `defn-`, and a definition
  inside another form, `(comment …)` included, are not printed; nor is the form that `#_`
  discards. `:private` counts when it is a key of the metadata map itself with the value
  `true`, or the short form.
- **It checks nothing**: brackets that do not match and a string that is not closed are not
  refused. A file that cannot be read is `inspector: PATH: ` and the system's message.
- A column counts characters, not bytes; a tab is one.

### A summary, a bundle and a report

```
inspector summary FILE
inspector bundle FILE
inspector report FILE
```

The three files that the engine writes for another reader, each read from its section of
[`formats.md`](../build-engine/docs/formats.md): a [graph
summary](../build-engine/docs/formats.md#graph-summary), a [declaration
bundle](../build-engine/docs/formats.md#declaration-bundle) and an [artifact
report](../build-engine/docs/formats.md#artifact-report). They take the place of
`decode-summary.pl` and `decode-artifacts.pl`.

- **Every field of the file is printed, one thing a line, each in one writing**: two files
  are the same bytes exactly when they print the same lines, the `places` lines of a
  summary apart. A test compares lines, and the inspector compares nothing: the comparison
  of two summaries, their changed entries and the closure over their edges, which the Perl
  made, is [the test's](../build-systemtest/docs/cases.md#what-the-group-adds-2).
- A text is between `"`, as [`action`](#an-action-and-the-known-answer-table) writes it:
  `\"`, `\\`, and `\xHH`, two lowercase digits, for every byte that is not printable ASCII.
  A count and an offset are decimal. A reference is `blob,SIZE,b3:HEX`.
- **A file that is refused prints nothing on standard output**: the status is 1, with
  `inspector: FILE: ` and the first reason that the reading meets, in the order of the
  bytes. A file that cannot be read is the system's message, as for every verb.
- **Common to the three**: `truncated`, for a field that goes beyond the end of the file;
  `trailing bytes`, after the last field; `invalid UTF-8`, in a text; `unknown executable
  flag`, for another byte than 0 and 1; `invalid reference`, for a reference whose kind is
  not a blob or whose algorithm is not BLAKE3.
- **The syntax of a name, of a label and of a path is not checked** beyond what a reason
  below says: the files are the engine's, and what is printed is compared.

**`summary`**:

```
projects N
project "NAME" product "PRODUCT" targets N
name "TARGET"
targets N
target "LABEL"
places ENTRY LENGTH IDENTITY
implementation "TEXT"
rule "RULE"
fields N
field "NAME" string|atom "TEXT"
field "NAME" list N
item string|atom|glob "TEXT"
dependencies N
dependency "LABEL"
inputs N
input "PATH" executable 0|1 ref blob,SIZE,b3:HEX
```

- The lines follow the file: each project with its `name` lines; then each target, from its
  `target` line to its last `input` line; the `item` lines of a list after its `field`
  line.
- **`places`** is of the file, not of the entry: `ENTRY`, the offset of the first byte of
  the entry, the length of its label; `LENGTH`, the bytes of the whole entry; `IDENTITY`,
  the offset of the first byte of the text of the implementation identity, after its
  length. It is how a test changes one identity in a copy, with `box patch`, by a text of
  the same length.
- The scalar tags 1, 2 and 3 are `string`, `atom` and `glob`.
- **It refuses**, beyond the common reasons: `expected graph summary v1`, for a file that
  is shorter than a header or has another one, another version included: the projects of
  another version are not printed; `projects out of order`, `target names out of order`,
  `targets out of order`, `fields out of order` and `inputs out of order`, for a list
  whose names, labels or paths are not strictly increasing, bytewise; `targets are not the
  labels of the projects`, when the labels of the entries are not, one for one, the
  `PROJECT:TARGET` of the first list; `unknown dependency`, for one that is no such label;
  `duplicate dependency`; `unknown scalar tag`; `glob outside a list`; `invalid
  implementation identity`, for a text that is not a name, one space, and a decimal number
  from 1 without a zero at its start.

**`bundle`**:

```
packages N
package "PATH" project "NAME" product "PRODUCT"
targets N
target "NAME"
rule "RULE"
fields N
field "NAME" string|atom "TEXT"
field "NAME" list N
item string|atom|glob "TEXT"
exports N
export "TARGET" product|public
```

- Each package has its line, then its targets, then its exports. **The `rule`, `fields`,
  `field` and `item` lines of a target are, byte for byte, those that `summary` prints for
  the entry of that target**: a test shows with them that a summary holds a declaration as
  it was evaluated.
- **It refuses**: `expected declaration bundle v4`; `expected declaration set v4`, for a
  package whose bytes start otherwise; `trailing bytes in a set`, when the fields of a set
  end before its length; `truncated`, also for a set that is longer than its length;
  `packages out of order`, `targets out of order`, `fields out of order`, `exports out of
  order`; `unknown scalar tag`; `glob outside a list`; `unknown visibility`.
- **It does not check that an export names a target of its set**: that is the engine's, and
  a case gives the engine a bundle that breaks it.

**`report`**:

```
consumer "NAME"
targets N
target "LABEL" producer none
target "LABEL" producer "TOOLCHAIN" "PLATFORM"
artifacts N
artifact "NAME" kind KIND ["OWNER" "NAME"] role "ROLE" abi "ABI"|absent executable 0|1 ref blob,SIZE,b3:HEX
requirements N
beside "NAME"
capability "NAME" "PATH"
```

- `KIND` is `executable`, `static-archive`, `log` or `opaque`, the last with its two texts,
  as in `action`. Each target has one of the two `target` lines, then its artifacts; each
  artifact its `requirements` line, then its requirements.
- **It refuses**, beyond the common reasons: `expected artifact report v1`; `no target`,
  for an empty list, which no command writes: `artifacts` requires a label; `targets out of
  order`, `artifacts out of order`; `unknown producer tag`, `unknown kind tag`, `unknown ABI
  tag`, `unknown requirement tag`; `requirements out of order`, when they are not the
  beside ones by name, then the capabilities by name, then by path, each strictly
  increasing; `invalid artifact name`, for an artifact or a beside name that is empty, `.`
  or `..`, or holds a `/` or a NUL byte: a reader places an artifact by its name; `beside
  names the artifact itself`; `beside names no artifact of the target`, checked when the
  target is read whole; `invalid capability path`, for one that does not start with `/`,
  or has an empty component, `.` or `..`.

**What the three readers do where the above was silent**, as they are written:

- **A file that is shorter than its header** is the `expected …` reason of its verb, for
  `bundle` and `report` as for `summary`; so is a set whose length is fewer than six bytes,
  `expected declaration set v4`. **The length of a set is taken first**: one that goes
  beyond the file is `truncated`, whatever its bytes are; a field that goes beyond the end
  of its set is `truncated` too.
- The usage lines are `inspector summary FILE`, `inspector bundle FILE` and `inspector
  report FILE`.
- **The label of an entry of a summary is judged as it is read**: its order first, so a
  label that is below the one before it, or equal to it, is `targets out of order`; then
  that a project has it, or `targets are not the labels of the projects`. The count of the
  entries is compared after the last: an entry that is missing has that second reason.
  The order of the entries is that of their labels, which is not always that of the
  projects: `a-b:x` is below `a:x`, and the project `a` is below `a-b`.
- **An implementation identity** is a name of [the build
  files](../build-engine/docs/build-files.md), `[a-z][a-z0-9-]{0,63}`, one space, and
  decimal digits of any count, the first no `0`.
- The tag 4, which opens a list, is `unknown scalar tag` for an item of a list.
- **A capability path**: `/` alone has an empty component, and is refused. **A path that
  holds a NUL byte is refused too**, `invalid capability path`: the rule of the engine
  excludes it, and an artifact name with one is refused. *The reader accepts it today.*
- A size is printed as the unsigned number of its eight bytes, whatever its value.

### What is to come

Nothing: the two verbs that this section named, `report` and `summary`, are above, with
`bundle`, which the case `summarize` needs to compare a summary with what was evaluated.
With them the inspector replaced every Perl decoder of the engine's shell tests, which left with
[the last of their cases](../build-systemtest/docs/cases.md#what-leaves-with-the-last-group). Two
stay for other readers: `decode-summary.pl` for the handoff replay, and `decode-artifacts.pl` for
the shell suite of the package manager.
A new verb is named here first, and specified in this document before it is written.

TEST-ADR-0001 gives a testkit one main artifact. This one has two targets, a specimen and a
tool; the tool is the main one.

## Checks

Each line names the criterion of the milestone M0007 that it serves.

- the target builds with the engine, and restores the five files with the flags of the table;
  a second build executes nothing (`M0007 11`, `M0007 12`);
- the witness restored by `hlab-build`, started by an absolute and by a relative path, prints
  the lines of this document for no argument, for an empty one, for one with spaces, with a
  line feed, with a `"` and with a byte above `0x7f` (`M0007 11`);
- with `libm.so.6` moved away, the launcher gives the status and the line of the table
  (`M0007 11`);
- the handoff replay builds the target with the product `build`: its lists of executed actions
  gain those of this target, and the comparison of two generations its five files (`M0007 12`);
- the inspector scenario checks `same` for a file and its copy, and `differ at` for both a
  changed byte and the end of a shorter file. It checks all six lines of the ELF report, the
  presence of each of the four optional properties, and both refusals. It checks a needle at
  the start, at the end and across the 4 KiB boundary, and a file that lacks the needle
  (`M0007 11`).
