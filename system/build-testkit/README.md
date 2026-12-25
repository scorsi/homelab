# build-testkit

The compiled tooling of the build product that exists for tests: one relocatable program, the
witness, which the scenario [`distribution`](../build-systemtest/README.md#distribution) places
in an environment and runs. A second program, the [inspector](#the-inspector), with which the
scenario will examine files, is specified here and not written yet.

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

**The launcher** is the engine's, not this project's; what the scenario asserts of it is:

| Case | What is seen |
|---|---|
| the five files lie in one directory, wherever it is | the program runs, with the bundled loader and libraries: with `LD_DEBUG=libs` in its environment, standard error has `calling init: DIR/libc.so.6` and `calling init: DIR/libm.so.6`, `DIR` being the absolute path of that directory |
| `libm.so.6` is not beside it | exit status 1; standard output empty; standard error is the one line `PATH: missing distribution file: libm.so.6`, `PATH` as the launcher was started; the program is not started |

## Where the source comes from

The shell case `distribution` of the [acceptance suite of
`hlab-build`](../build-cli/tests/acceptance/README.md) builds its witness from the fixture
`ocaml-native`, to whose `program.ml` it appends two lines: a check of the arguments `two words`
and the empty one, and the line `argv0: PATH`. **`src/witness.ml` is written from those two
lines**, the check made a printing of every argument. It takes nothing else of the fixture: the
line `ABI …; clock …` that the fixture prints first, its libraries, its C stub and the store's
archive are of the case `ocaml-native`, and stay there.

**The shell case still builds its own copy**, from its fixture, for the checks that it keeps:
it edits the build file of what it builds and builds it twice. It no longer runs the moved
bundle, and has lost the two appended lines. It is removed, whole, when the scenario carries
its checks on this target, which the engine will build inside an environment; the fixture
`ocaml-native` stays, for the case of that name.

## The inspector

**Nothing of it is written yet**: this section says what the program does, for whoever writes
it and for whoever tests it.

| | |
|---|---|
| Label | `build-testkit:inspector` |
| Rule | `ocaml-binary`, output `inspector`, with `:distribution :relocatable` |
| Source | `src/inspector.ml`, one file, with the standard library alone |
| Export | `^{:export :product}` |

It is what an environment lacks to look at bytes: `/bin/sh` compares no binary file, reads no
ELF header and finds no string in one. **It says what it sees and judges nothing**: the test
asserts on its standard output. It replaces `check-distribution-elf.pl` of the acceptance
suite of `hlab-build`, which goes with the shell case: an environment has no Perl, and the
check is the same whatever language reads the header.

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
  none of the three, with the three lines above on standard error.
- A file that cannot be read is exit status 1 and `inspector: PATH: MESSAGE` on standard error,
  with the system's message. For `elf`, a file that is no ELF64, little-endian, of version 1,
  for x86-64, with program and section headers, or whose headers lead outside the file, is
  exit status 1 and `inspector: PATH: not a 64-bit x86-64 ELF file` or
  `inspector: PATH: truncated ELF structure`.
- It reads a file whole: the files of a distribution are a few megabytes.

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
- once it is written, the inspector says `same` for a file and its copy, and `differ at` the
  first byte changed, the end of the shorter included; it gives the six lines of a known ELF
  file, `present` for each
  of the four things when a file has it, and its two refusals; it finds a needle at the start,
  at the end and across a boundary of what it reads at once, and none in a file that lacks
  it (`M0007 11`).
