# Command line

`hlab-package` has two commands. Every option shown is required: nothing has a default. An
option given twice, an unknown option, a missing option or a relative path is a `usage` error.

```
hlab-package candidate --config FILE --workspace DIR --revision REVISION --platform PLATFORM
                       --hlab-build FILE --build-config FILE --store DIR --index DIR
                       --scratch DIR --trace FILE --work DIR LABEL...
hlab-package install   --store DIR --candidate REF --root DIR
```

- Every `FILE` and `DIR` is an absolute path without NUL.
- A `LABEL` is `PROJECT:PACKAGE`, two [names](../../package-manager/docs/package-files.md#names).
  `candidate` takes at least one; a label given several times is one request.
- `REF` is the text form of a node reference of the store, `node,SIZE,b3:HEX`. A reference of
  another kind is a `usage` error.
- An option is never the value of another: a value that starts with `--` is a `usage` error.

## `candidate`

Prepares a [candidate](../../package-manager/docs/candidates.md) for the named packages and those
they require, and writes it into the store.

| Option | Meaning |
|---|---|
| `--config FILE` | The [configuration](#configuration) of the package host. |
| `--workspace DIR` | The workspace root: the package files, the build files and the sources. |
| `--revision REVISION` | The [source revision](../../package-manager/docs/candidates.md#the-source-revision) that the candidate records. Nothing verifies it. |
| `--platform PLATFORM` | The [platform](../../package-manager/docs/package-files.md#names) that the candidate is for. |
| `--hlab-build FILE` | The executable `hlab-build` to run. |
| `--build-config FILE` | The configuration of the build engine, given to `hlab-build` as its `--config`. |
| `--store DIR` | An existing store instance: `hlab-build` publishes the build outputs there, and `hlab-package` the trees and the nodes. It is never created. |
| `--index DIR` | The action index of the build engine. |
| `--scratch DIR` | The scratch directory of the build engine. |
| `--trace FILE` | The execution trace that the build engine appends to. |
| `--work DIR` | An existing directory, [outside](#the-paths-of-candidate) the workspace, the store, the index and the scratch directory, in which `hlab-package` creates one private directory for its temporary files, the artifact reports, and [removes it](../../package-manager/docs/installation.md#failure) before it exits, unless the removal fails, which is reported, or the command is killed. |

- `--revision`, `--platform` and the labels are checked when the command line is read: a
  malformed one is a `usage` error.
- The private directory is `WORK/hlab-package.XXXXXX`, created with mode `0700`. It is removed
  whether the command succeeds or fails, as the [staging directories of an
  installation](../../package-manager/docs/installation.md#failure) are: only what the command
  created is removed, and what cannot be removed is reported. A command that is killed leaves it.

### The paths of `candidate`

- `--work` may be neither the directory of `--workspace`, `--store`, `--index` or `--scratch` nor
  a directory inside it. The reports would otherwise be written among the sources, the objects of
  the store, the entries of the index or the files of an action. It may hold any of them: the
  command writes nothing in `WORK` but its private directory.
- This is checked first, before the index of projects is built and before anything is written or
  run, in the order of the options above, on paths whose symbolic links are followed. The refusal
  is a `usage` error, exit status 2: `--work WORK is inside --OPTION DIR`, both as given. A path
  that cannot be resolved, one that does not exist yet included, is not compared: `WORK` cannot
  lie in it, or what uses it reports it.
- `--store`, `--index`, `--scratch` and `--trace` are given to `hlab-build` unchanged. The
  constraints between them (outside the workspace, a dedicated scratch) are the build engine's,
  and [it reports them](../../build-cli/docs/cli.md) when it is run.

Standard output, in this order:

```
(the lines that each run of hlab-build writes: hit, executed, failed, skipped, rejected)
package LABEL REF
candidate REF
```

- `hlab-build` inherits the standard output and the standard error of `hlab-package` and writes
  its own lines and diagnostics there, unchanged.
- One `package` line for each package of the candidate, those that the named packages require
  included, in bytewise order of labels, with the reference of its package node. Then one
  `candidate` line with the reference of the candidate node. They are written only when the
  candidate is in the store: a command that fails writes neither.
- `REF` is `node,SIZE,b3:HEX`.

## `install`

[Installs](../../package-manager/docs/installation.md) a candidate from a store into a root that
does not exist.

| Option | Meaning |
|---|---|
| `--store DIR` | An existing store instance that holds the closure of the candidate. Nothing is written to it. |
| `--candidate REF` | The reference of the candidate node. |
| `--root DIR` | The root to create. It must not exist; its parent directory must, and is [outside the store](../../package-manager/docs/installation.md#the-destination). |

`install` reads no configuration, no workspace and no package file, evaluates nothing and starts
no process.

Standard output, written once the root exists:

```
package LABEL REF
installed REF
```

One `package` line for each package of the root, in bytewise order of labels, then the
reference of the candidate.

## Standard output

The lines above are written at the end, once the candidate is in the store or the root is
published. When they cannot all be written, on a full device or because the reader of a pipe has
closed it, the command fails with exit status 1 and `error system ` followed by the system's
message, `No space left on device` or `Broken pipe`. It is not ended by the signal `SIGPIPE`. What
the command made stays: the candidate in the store, or the complete root. A diagnostic that
cannot be written to standard error is lost, and changes no exit status.

## Configuration

`candidate` reads the configuration of the package host: a text file of lines
`KEYWORD SP ARGUMENTS LF`, in any order, with no comment or blank line.

```
package-manager-config 1
eval-time-limit-ms MILLISECONDS
eval-memory-limit-bytes BYTES
eval-depth-limit DEPTH
language-library PATH
namespace-project ABSOLUTE_PATH
```

- `package-manager-config 1` appears exactly once. Another version is a malformed line.
- The three limits bound each evaluation of a package file and each reading of a first form
  ([evaluation](../../package-manager/docs/package-files.md#evaluation)). Each appears exactly once.
  `eval-time-limit-ms` and `eval-memory-limit-bytes` are decimal numbers from `1` to
  `18446744073709551615`; `eval-depth-limit` is a decimal number from `1` to `10000`.
- `language-library PATH` appears exactly once; `PATH` is the rest of the line. It names the
  project that holds the language's standard library: a relative path is a project directory of
  the workspace (`foundation/sexp-lang` in this repository), an absolute one a directory outside
  it.
- `namespace-project ABSOLUTE_PATH` may appear any number of times; the path is the rest of the
  line. It names a project outside the workspace whose modules package files may require, for a
  workspace that does not hold the package vocabulary.
- What the two kinds of lines name is checked when the
  [index](../../package-manager/docs/package-files.md#projects-and-the-index) is built, not when the
  file is read.
- The file is not the configuration of the build engine, which `--build-config` names: each
  host states its own limits and where its own vocabulary is read from. No line of one file is
  read by the other program.

`config` errors, the first that applies:

| Case | Text |
|---|---|
| the file cannot be read | the system's message |
| the file does not end with LF | `FILE: missing final LF` |
| a line with NUL, with invalid UTF-8, with an unknown keyword, with a malformed number, a number out of range, a relative `namespace-project` path, a `language-library` path that is neither absolute nor a [path](../../package-manager/docs/package-files.md#names), or a line that repeats a limit, the header, `language-library` or a `namespace-project` path | `FILE: malformed or duplicate line N`, `N` counting from 1 |
| no header | `FILE: missing package-manager-config 1` |
| a limit is missing, the first of `eval-time-limit-ms`, `eval-memory-limit-bytes`, `eval-depth-limit` | `FILE: missing KEYWORD` |
| no `language-library` | `FILE: missing language-library` |

## Errors and exit status

A failure is written to standard error as `error CODE TEXT`, on one line: a line feed in the text is
written as the two characters `\n`. A diagnostic of an evaluation has more lines
([diagnostics](../../package-manager/docs/package-files.md#diagnostics)). Exit status `0` is
success, `1` a command failure, `2` a `usage` or `config` error.

| Code | When |
|---|---|
| `usage`, `config` | Command line or configuration. |
| `index` | The [index of projects](../../package-manager/docs/package-files.md#projects-and-the-index) refuses the workspace or an external project. |
| `evaluation-syntax`, `evaluation-analysis`, `evaluation-load`, `evaluation-invalid`, `evaluation-runtime`, `evaluation-time-limit`, `evaluation-memory-limit`, `evaluation-depth-limit` | The [evaluation](../../package-manager/docs/package-files.md#diagnostics) of a package file, or the reading of a first form. |
| `package` | A [check of the candidate](../../package-manager/docs/candidates.md#checks) fails: the package graph, the platform, a layout, a requirement, a command, a collision. |
| `build` | `hlab-build` could not be run, failed, or wrote a report that cannot be used ([running the engine](../../package-manager/docs/candidates.md#running-the-engine)). |
| `node` | A package or candidate node is refused ([formats](../../package-manager/docs/formats.md), [installation](../../package-manager/docs/installation.md#nodes)). |
| `store` | A store operation failed for another reason than corruption: an absent object, an instance that cannot be opened, a filesystem failure. |
| `store-corrupt` | The store detected corruption. |
| `install` | The destination or the staging of an [installation](../../package-manager/docs/installation.md) failed. |
| `system` | A failure of the system that no other code covers: the private directory of `candidate` cannot be created or removed, standard output cannot be written, or memory is exhausted (`out of memory`). The text is `PATH: ` and the system's message, `cannot remove PATH: ` and a reason, or the message alone. |

The texts of the `usage` errors:

| Case | Text |
|---|---|
| no command, or another word | `expected candidate or install` |
| an option that the command does not take, or given twice | `unknown or duplicate option --NAME` |
| an option without a value, or whose value starts with `--` | `missing value for --NAME` |
| a required option that is absent, the first in the order of the synopsis | `missing --NAME` |
| a path option whose value is not absolute or holds NUL | `expected absolute path for --NAME` |
| `--revision` that is not a [revision](../../package-manager/docs/candidates.md#the-source-revision) | `invalid revision` |
| `--platform` that is not a [platform](../../package-manager/docs/package-files.md#names) | `invalid platform` |
| `--candidate` that is not `node,SIZE,b3:HEX` | `invalid candidate reference` |
| an argument of `candidate` that is not a label | `unexpected argument VALUE` |
| any argument of `install` beyond its options | `unexpected argument VALUE` |
| `candidate` without a label | `expected a package label` |
| `--work` in a directory that [it must be outside of](#the-paths-of-candidate) | `--work WORK is inside --OPTION DIR` |

Options are read left to right: the first fault in that order is reported, and a missing option
is found once every argument is read. The last case is found once the configuration is read.
