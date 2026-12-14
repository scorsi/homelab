# Command line, M0003

The acceptance suite drives only this interface.
Every option shown is required unless marked optional. Paths given on the command line are
absolute. An option given twice, an unknown option or a relative path is a `usage` error.

```
hlab-build build    --config FILE --workspace DIR --store DIR --index DIR --scratch DIR
                    --trace FILE --out DIR [--declarations FILE] [--test-fault FAULT]... LABEL...
hlab-build evaluate --config FILE --workspace DIR --emit FILE
hlab-build plan     --config FILE --workspace DIR [--declarations FILE] --emit-actions DIR
                    [--assume-output LABEL NAME EXECUTABLE REF]... LABEL...
hlab-build affected --config FILE --base DIR --head DIR
hlab-build store-create --store DIR --layout-version VERSION --algorithm ALGORITHM --encoding ENCODING
```

- `--workspace`, `--base`, `--head`: workspace roots. `--store`: an existing store instance.
  `build` never creates or upgrades it. `--index`: the action index (see
  [formats](formats.md#index-directory)). `--scratch`: where
  actions run. `--trace`: file to which the engine appends its [execution trace](execution.md). `--out`: a
  directory that must not exist; it is created and receives the outputs of the requested
  targets as `OUT/PROJECT/TARGET/OUTPUT`.
- Store, index, scratch, trace and output paths must lie outside the workspace.
- `--scratch` must be a dedicated directory, disjoint from the workspace, store, index, output,
  trace file and the trace file's containing directory. Neither path in a pair may equal or
  contain the other. The engine resolves symlinks in existing path components, including
  ancestors of a path that does not yet exist. An overlap is a `usage` error.
- The engine creates `--scratch` if absent (its parent must exist). Builds may share it. A cache
  miss waits for exclusive use of scratch for that action only; the engine releases it after
  publishing the action's outputs into the store and recording its result in the trace, before
  validation or index publication. Cache hits do not wait or clean scratch. Do not rename, mount
  over, or edit the directory or use any of its descendants as another build's scratch.
  See [scratch cleanup](execution.md#scratch-reservation-and-cleanup) for recovery.
- `--declarations`: a [declaration bundle](formats.md#declaration-bundle) used instead of
  discovering and evaluating `build.sexp` files (core-only runs). Inputs still come from the workspace.
- A `LABEL` is `PROJECT:TARGET`. The build covers the requested targets and, transitively,
  the targets they link.

## Configuration

A text file of lines `KEYWORD SP ARGUMENTS LF`, in any order, with no comment or blank line.

```
build-engine-config 2
eval-time-limit-ms MILLISECONDS
eval-memory-limit-bytes BYTES
toolchain-root NAME ABSOLUTE_PATH
environment NAME VALUE
```

- `build-engine-config 2` appears exactly once. Unknown keywords, malformed numbers and duplicate
  limits, toolchain names or environment names are `config` errors.
- Each limit may appear at most once. A missing limit is not a configuration error: evaluation
  cannot start, and the command fails with `evaluation-limit-missing` before evaluating any file.
- `toolchain-root`: `NAME` as used in build files and in `WORKSPACE/toolchains.sexp`. The
  absolute root is the rest of the line and may contain spaces. A bootstrap run is itself the
  toolchain root. `build` and `plan` need a root for each toolchain used by the requested targets
  or their dependencies. `evaluate` and `affected` do not open the catalog or toolchain roots.
- `environment`: `VALUE` is the rest of the line and may contain spaces. These are the only
  variables the launcher receives.

The [catalog](formats.md#toolchain-catalog) declares the launcher, pinned manifests and installed
closure. The engine requires the declared host to match the running Linux host and the declared
target to match the action platform. It hashes the selected closures in full on every `build`
and `plan`, even for cache hits or pending consumers. Neither the local configuration nor the
bootstrap supplies an identity string. Linux's base shell and utilities (such as `/bin/sh` and
`env`) are trusted platform inputs outside the identity; host compilers are not.

## Build

1. Establish watch coverage over workspace directories, excluding `.git` entries. Without
   `--declarations`, directories named `build.sexp` are not watched: their parents are covered,
   and discovery will reject them. Then discover and evaluate packages, resolve inputs and build
   the graph. Read the root toolchain catalog with watch coverage, establish and keep coverage over
   the selected closure members, pin files and their containing directories, then measure their
   identities. Only the named entries of containing directories are relevant unless the directory
   is itself in a declared `tree`. Any error stops here and no action is requested.
2. Open the store and visit the covered targets in dependency order; ties are broken by label,
   bytewise. An invalid store instance fails before any cache lookup or execution request.
   For each target: compute the references of its inputs without storing them, compute its
   action and key, look up the index. A missing entry or missing output can cause a cache miss;
   a store error or detected corruption cannot.
   - **hit**: use the recorded outputs; nothing is executed and no input is stored.
   - **miss**: publish the inputs in the store, then request execution. An input whose published
     reference differs from the one computed for the key invalidates the attempt
     (`inputs-changed`). A provisional result is
     validated only if no relevant workspace or toolchain event and no loss of watch coverage
     occurred since coverage was established in step 1; it is then published in the index.
3. A failed execution marks the target `failed` and every target that links it `skipped`;
   other targets continue. An invalidated attempt (`inputs-changed`, `watch-coverage-lost`)
   stops the build at once and publishes nothing for that attempt.
4. If every covered target succeeded, materialize the requested targets' outputs into `--out`.

Report lines on standard output, in this order of events:

```
hit LABEL KEY
executed LABEL KEY
failed LABEL KEY
skipped LABEL
rejected LABEL KEY OUTPUT REF [OUTPUT REF]...
output LABEL OUTPUT REF
```

`rejected` lists the provisional outputs of an invalidated attempt; they stay in the store.
Each line is written and flushed when its event occurs. `executed` is written once the result is
validated, before its index publication: it reports a validated execution, not a durable cache
entry, so an interrupted publication still leaves it in the report.

## Store creation

`store-create` creates an empty store at a new absolute path whose parent directory
already exists. It requires no build configuration or workspace. For example:

```sh
hlab-build store-create --store /path/to/store --layout-version 1 --algorithm b3 --encoding none
```

All three configuration values are explicit. `--layout-version` takes an unsigned
32-bit decimal integer. Missing options, a relative path, or a malformed version
are `usage` errors. An unsupported configuration, an existing path or another
store creation failure is an `execution` error. A failed or interrupted creation
may leave an incomplete directory; `build` will not complete it.

## Other commands

- `evaluate` writes the workspace's declaration bundle to `--emit` (a new file).
- `plan` discovers, measures and resolves watched inputs without executing tools. For every
  covered target whose consumed outputs are known,
  it prints `action LABEL KEY` and writes the action bytes to `DIR/PROJECT/TARGET.action`;
  otherwise it prints `pending LABEL`. `--assume-output` supplies a linked target's output, so
  its consumers can be keyed. `DIR` must not exist.
- `affected` prints `affected LABEL`, sorted bytewise, for every target that exists in only one
  workspace, whose declaration or resolved inputs (paths, executable flags, contents) differ, or
  that links an affected target in either workspace. It uses neither the store nor the index.

## Errors and exit status

Errors are written to standard error as `error CODE TEXT`. Exit status `0` is success, `1` a
command failure, `2` a `usage` or `config` error.

For a located evaluation error the exact format is `error evaluation-CODE PATH:LINE:COLUMN:
message`, on one line. The line and byte column are 1-based; LF starts a new line. If a
file-wide error has no position (for example `time-limit` or `memory-limit`), the format is
`error evaluation-CODE PATH: message`. A missing configuration limit has no build file or
position: `error evaluation-limit-missing configuration requires both evaluation limits`.

| Code | When |
|---|---|
| `usage`, `config` | Command line or configuration. |
| `evaluation-limit-missing` | A limit is missing from the configuration. |
| `evaluation-time-limit`, `evaluation-memory-limit`, `evaluation-syntax`, `evaluation-prohibited`, `evaluation-invalid`, `evaluation-runtime` | The evaluation [codes](language.md#evaluation); the text names the build file. |
| `graph` | Package, input or graph resolution. |
| `execution` | A command failed, scratch could not be safely prepared, a declared output is missing, or a store operation failed for a reason other than object corruption (including failure to open an invalid store instance). |
| `toolchain` | A missing or malformed catalog, invalid toolchain selection, pin or installed closure. |
| `inputs-changed` | A workspace or toolchain event invalidated an attempt. |
| `watch-coverage-lost` | Watch coverage was lost; the attempt is invalid. |
| `index-corrupt`, `store-corrupt` | Detected corruption. |

## Test faults

`--test-fault` exists for the acceptance suite only.

- `watch-loss-after-request=N`: after the `N`th execution request returns, behave as if watch
  coverage had been lost.
- `index-kill=STEP:N`: at publication `N`, immediately after `STEP` (`written`, `synced` or
  `renamed`), terminate the process with `SIGKILL`.
