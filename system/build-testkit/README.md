# build-testkit

The compiled tooling of the build product that exists for tests: one relocatable program, the
witness, which the scenario [`distribution`](../build-systemtest/README.md#distribution) places
in an environment and runs.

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

**The shell case is removed**, with the two lines that it appended. The fixture `ocaml-native`
stays, for the case of that name. What the shell case showed of the files of a distribution,
on a witness of its own, [the handoff
replay](../../bootstrap/README.md#the-relocatable-distributions) shows on this target and on
the engine.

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
- the handoff replay checks [the five
  files](../../bootstrap/README.md#the-relocatable-distributions) of this target as it does
  those of the engine, and builds this target once more on another scratch root and another
  workspace (`M0007 11`).
