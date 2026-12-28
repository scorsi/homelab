# Command line

The [scenarios of the command line](../../build-systemtest/docs/cases.md) drive only this interface.
Every option shown is required unless marked optional. Paths given on the command line are
absolute. An option given twice, an unknown option or a relative path is a `usage` error.

```
hlab-build build    --config FILE --workspace DIR --store DIR --index DIR --scratch DIR
                    --trace FILE --out DIR [--declarations FILE] [--test-fault FAULT]...
                    [--product PRODUCT] [LABEL...]
hlab-build artifacts --config FILE --workspace DIR --store DIR --index DIR --scratch DIR
                    --trace FILE CONSUMER --emit FILE LABEL...
hlab-build evaluate --config FILE --workspace DIR --emit FILE
hlab-build summarize --config FILE --workspace DIR [--declarations FILE] --emit FILE
hlab-build plan     --config FILE --workspace DIR --scratch DIR [--declarations FILE] --emit-actions DIR
                    [--store DIR --assume-report LABEL ACTION-ID REF ...]
                    [--assume-output LABEL NAME EXECUTABLE REF]... [--product PRODUCT] [LABEL...]
hlab-build affected --config FILE --base DIR --head DIR [--product PRODUCT]
hlab-build affected --base-summary FILE --head-summary FILE [--product PRODUCT]
hlab-build describe --config FILE --workspace DIR
hlab-build store-create --store DIR --layout-version VERSION --algorithm ALGORITHM --encoding ENCODING
```

- `--workspace`, `--base`, `--head`: workspace roots. `--store`: an existing store instance.
  `build` never creates or upgrades it. `--index`: the action index (see
  [formats](../../build-engine/docs/formats.md#index-directory)). `--scratch`: where
  actions run. `--trace`: file to which the engine appends its [execution trace](../../build-engine/docs/execution.md). `--out`: a
  directory that must not exist; it is created and receives the outputs of the requested
  targets as `OUT/PROJECT/TARGET/OUTPUT`.
- Store, index, scratch, trace and output paths must lie outside the workspace. `build` and
  `artifacts` write their output and their trace neither into the store or the index nor over
  each other: [the paths of `build` and `artifacts`](#the-paths-of-build-and-artifacts).
- `--scratch` must be a dedicated directory, disjoint from the workspace, store, index, output,
  trace file and the trace file's containing directory. Neither path in a pair may equal or
  contain the other. The engine resolves symlinks in existing path components, including
  ancestors of a path that does not yet exist. An overlap is a `usage` error.
- The engine creates `--scratch` if absent (its parent must exist). Builds may share it. A cache
  miss waits for exclusive use of scratch for that action only; the engine releases it after
  publishing the action's outputs into the store and recording its result in the trace, before
  validation or index publication. Cache hits do not wait or clean scratch. Do not rename, mount
  over, or edit the directory or use any of its descendants as another build's scratch.
  See [scratch cleanup](../../build-engine/docs/execution.md#scratch-reservation-and-cleanup) for recovery.
- `plan` resolves `--scratch` to the same effective absolute path as `build`, but does not
  create, lock or clean it. That path is part of every action's key.
- `--declarations`: a [declaration bundle](../../build-engine/docs/formats.md#declaration-bundle) used instead of
  discovering and evaluating `build.sexp` files (core-only runs). Inputs still come from the workspace.
  Such a run reads no build file, neither the language library nor a namespace project. `build`
  measures the bundle again when it validates an action: one that was written, replaced, removed
  or moved since it was read is `inputs-changed`
  ([declaration bundle](../../build-engine/docs/build-files.md#provenance-watch-coverage-and-effects)).
- A CLI `LABEL` is `PROJECT:TARGET`. Export and visibility rules concern dependency references,
  not explicit CLI requests. The build covers the requested
  targets and, transitively, the targets they link. [`artifacts`](#artifacts) alone asks for its
  labels on behalf of [a consumer](#the-consumer-check), a project or a file of the system, and
  checks them for it.
- `artifacts` requires a target label and takes no `--product`.
- `build` and `plan` require a target label or `--product PRODUCT`. `--product` requests every
  target of every member of that product, including tests and unexported targets.
  It can be combined with target labels; overlapping requests are deduplicated.
  An unknown product is a `graph` error. A declared product with no targets selects none.
  For example, `hlab-build build ... --product content-addressed-store` requests the store's
  archive, C header, Rust library, test tool, Rust tests and C ABI caller; it does not install anything.

## Configuration

A text file of lines `KEYWORD SP ARGUMENTS LF`, in any order, with no comment or blank line.

```
build-engine-config 3
eval-time-limit-ms MILLISECONDS
eval-memory-limit-bytes BYTES
eval-depth-limit DEPTH
language-library PATH
namespace-project ABSOLUTE_PATH
toolchain-root NAME ABSOLUTE_PATH
environment NAME VALUE
```

- `build-engine-config 3` appears exactly once. Unknown keywords, malformed numbers and duplicate
  limits, toolchain names or environment names are `config` errors. Every `config` error of a
  line is `FILE: malformed or duplicate line N`. Any other version is a malformed line: a
  version 2 file is refused.
- Each limit may appear at most once. `eval-time-limit-ms` and `eval-memory-limit-bytes` bound
  the time and the retained memory of an evaluation. `eval-depth-limit` is the nesting depth that
  an evaluation may reach, a decimal number from `1` to `10000`: the bound is the depth up to
  which the language guarantees that the host does not fail.
- A missing limit is not a configuration error. The three limits are required by every command
  that evaluates or reads a first form: `evaluate`, `summarize`, `plan` and `build` without
  `--declarations`, `affected` on workspaces, and `describe`. One that is missing fails the
  command before any file is read:
  `error evaluation-limit-missing configuration requires every evaluation limit`. `build` and
  `plan` also read the [catalog](../../build-engine/docs/build-files.md#toolchain-catalog)
  under the three limits when a covered target uses a toolchain, with `--declarations` too: one
  that is missing then fails the command before the catalog is read. A command that neither
  evaluates nor reads the catalog needs none.
- `language-library PATH` appears exactly once; `PATH` is the rest of the line. It names the
  project that holds the language's standard library, `foundation/sexp-lang` in this repository.
  A relative `PATH` is a package path, resolved in each workspace that the command evaluates; an
  absolute one names a directory outside them. Its absence is the `config` error
  `FILE: missing language-library`, for every command that reads the configuration. A `PATH`
  that is neither absolute nor a path is a malformed line.
- `namespace-project ABSOLUTE_PATH` may appear any number of times; the path is the rest of the
  line. It names a project outside the workspace whose modules build files may require, for a
  workspace that does not hold the build vocabulary. The same path twice is a duplicate line; a
  relative path is a malformed line.
- The engine checks what the two kinds of lines name when it builds the
  [index](../../build-engine/docs/build-files.md#projects-and-the-index), not when it reads the
  configuration. A package of the workspace named by an absolute path is a project found twice,
  `duplicate project …`, and its build file is read once; any other directory inside the
  workspace is refused: `PATH: external project inside the workspace`.
- No line selects a language version, a vocabulary or a rule: the binary registers its rules,
  and the vocabulary is read from the projects that hold it.
- `toolchain-root`: `NAME` as fixed by the backend and declared in `WORKSPACE/toolchains.sexp`. The
  absolute root is the rest of the line and may contain spaces. A bootstrap run is itself the
  toolchain root. `build` and `plan` need a root for each toolchain used by the requested targets
  or their dependencies. They do not read the catalog if none of those targets uses a toolchain.
  `evaluate`, `summarize`, `affected` and `describe` do not open the catalog or toolchain roots.
- `environment`: `VALUE` is the rest of the line and may contain spaces. These are the only
  variables any action step receives.

The [catalog](../../build-engine/docs/formats.md#toolchain-catalog) declares the launcher, pinned manifests and glue.
The engine requires the declared host to match the running Linux host and uses the declared
target as the action platform. For selected toolchains, `build` and `plan` compare the declared
manifests to the installed snapshots and hash the glue files. The engine does not read the pinned payloads
to establish their integrity; that is the installer's responsibility. Zig uses private local
and global caches under each action's fresh working directory. Linux's base shell and utilities
(such as `/bin/sh` and `env`) are trusted platform inputs outside the identity; host compilers
are not.

## Build

1. Establish watch coverage over workspace directories, excluding `.git` entries. Without
   `--declarations`, directories named `build.sexp` are not watched: their parents are covered,
   and discovery will reject them. Then discover and evaluate packages, covering what the
   evaluation reads outside the workspace
   ([watch coverage](../../build-engine/docs/build-files.md#provenance-watch-coverage-and-effects)),
   resolve inputs and build
   the graph. If any covered target uses a toolchain, read the root catalog with watch coverage, then
   establish and keep coverage over
   the selected glue and pin files, then measure the toolchain identities. Watch their containing
   directories for changes to the declared paths, not for changes to other installed files.
   Any error stops here and no action is requested.
2. Open the store and visit the covered targets in dependency order; ties are broken by label,
   bytewise. An invalid store instance fails before any cache lookup or execution request.
   For each action of a target, in its backend-declared order: resolve the input references
   (including any output of a previous action), compute its key and look up the index.
   Source inputs, including sources exported by dependencies, are hashed without storing them.
   A missing entry or missing output can
   cause a cache miss; a store error or detected corruption cannot.
   - **hit**: use the recorded outputs; nothing is executed, no input is stored and there is no
     second measurement.
   - **miss**: publish the inputs in the store, then request execution. An input whose published
     reference differs from the one computed for the key invalidates the attempt
     (`inputs-changed`). Stage the provisional entry in the index, then validate just before
     the publication rename. Validation checks for relevant events and loss of watch coverage
     since step 1. It rehashes the action's workspace sources and its toolchain's glue and
     rechecks the pin records against the identity used for the key, and it rehashes the files
     that step 1 read to make the graph and to select the toolchains, every build file and
     module, or the declaration bundle, and the catalog
     ([second measurement](../../build-engine/docs/build-files.md#provenance-watch-coverage-and-effects)):
     writes through an existing shared mapping need not produce watch events.
3. If an action supplies a discovery report, the planner reads its verified blob (at most
   1 MiB) and asks the backend to expand the target, on both hits and misses. A failed
   execution or a rejected report stops the remaining actions of the target and skips
   dependent targets; independent targets continue. Already validated action results remain reusable. An invalidated
   attempt (`inputs-changed`, `watch-coverage-lost`) stops the build at once and publishes nothing
   for that attempt.
4. If every covered target succeeded, publish any requested source export the store lacks, then materialize the
   requested targets' exported outputs into `--out`. Internal outputs, such as a Rust test
   executable, are not restored there.

Report lines on standard output, in this order of events:

```
hit LABEL ACTION-ID KEY
executed LABEL ACTION-ID KEY
failed LABEL ACTION-ID KEY
skipped LABEL
rejected LABEL ACTION-ID KEY OUTPUT REF [OUTPUT REF]...
output LABEL OUTPUT REF
```

`rejected` lists the provisional outputs of an invalidated attempt; they stay in the store.
`ACTION-ID` is unique within a target. Rust uses `compile` for compilation and `run` for the
test run. OCaml uses `discover`, per-source `mli-…` or `ml-…` IDs, `archive` for the library
archive, `link` for the executable and `run` for the test run. Neither the label nor the action
ID participates in the key.
Each line is written and flushed when its event occurs. `executed` is written only after validation,
the index commit rename and directory synchronisation. A blocked or interrupted report does not
prevent a validated entry from being reused. A later watched edit can still fail the rest of the
build without invalidating entries already committed.

### The paths of `build` and `artifacts`

`--out` and `--trace` of `build`, `--emit` and `--trace` of `artifacts` name places that the
command writes to. Each is refused where it would reach what another option names. The command
checks the paths before it creates anything: scratch, the index, the trace, an object, the
output.

- Paths are compared as those of `--scratch` are: absolute, once the symlinks of the components
  that exist are resolved, for a path that does not exist yet too. The rules hold whether the
  store, the index or the trace exist or not. Two paths **overlap** when they are equal or when
  one contains the other.
- Each refusal is a `usage` error, exit status 2. The checks are made in the order of the table
  and the first that fails is the one reported. `OUTPUT` is `--out` for `build` and `--emit` for
  `artifacts`.

  | Refused | Text after `error usage ` |
  |---|---|
  | `--emit` is the file of `--trace` | `--emit EMIT is the file of --trace` |
  | `OUTPUT` overlaps the trace file | `OUTPUT PATH overlaps --trace FILE` |
  | `OUTPUT` overlaps the store directory | `OUTPUT PATH overlaps --store DIR` |
  | `OUTPUT` overlaps the index directory | `OUTPUT PATH overlaps --index DIR` |
  | the trace file overlaps the store directory | `--trace FILE overlaps --store DIR` |
  | the trace file overlaps the index directory | `--trace FILE overlaps --index DIR` |
  | the store, the index, the trace or `OUTPUT`, in this order, is the workspace or is in it | `GIVEN must lie outside the workspace` |
  | scratch overlaps the trace file, the directory that holds it, the workspace, the store, the index or `OUTPUT`, in this order | `--scratch DIR overlaps OPTION PATH`, `OPTION` being `--trace directory` for the second |
  | `OUTPUT` exists, whatever is there | `PATH already exists` |

  `EMIT` and `GIVEN` are the path as given; `PATH`, `FILE` and `DIR` are resolved paths.
- A path that cannot be resolved, a dangling symlink for example, is the `usage` error `GIVEN: `
  and the system's message. It is reported when the first check that needs the path is reached.
- One directory may hold them all: `W/store`, `W/index`, `W/scratch`, `W/traces/build` and
  `W/out` are valid together. The trace has a directory of its own there, because scratch may
  not lie in the directory that holds the trace.

## Artifacts

`artifacts` builds the requested targets as [`build`](#build) does and, instead of restoring
their outputs into a directory, writes an
[artifact report](../../build-engine/docs/formats.md#artifact-report): what each requested
target exports, with the reference and the
[runtime requirements](../../build-engine/docs/rules.md#runtime-requirements) of each artifact.
It is how a program that does not contain the engine, the package manager first, learns what a
target produced. The engine reads no package file and knows nothing of packages.

```
hlab-build artifacts --config FILE --workspace DIR --store DIR --index DIR --scratch DIR
                     --trace FILE CONSUMER --emit FILE LABEL...

CONSUMER := --consumer PROJECT | --system-consumer PROJECT | --outside-consumer NAME
```

- Every option is required, **one of the three consumers and one only**, and at least one
  `LABEL`. `artifacts` takes neither `--product`,
  `--declarations`, `--out` nor `--test-fault`: each is an unknown option. A label given
  several times is one request.
- The consumer is on whose behalf the labels are asked: [three kinds](#the-consumer-check).
  `PROJECT` and `NAME` are names: another text is the `usage` error `invalid consumer name`.
  Any count of them but one, none, two or the three, is `error usage` and `one consumer is
  required`; another wrong argument of the command line is reported before that count.
- `--store`, `--index`, `--scratch` and `--trace` are those of `build`, under the same
  constraints.
- `--emit FILE` is a new file, outside every location that the command writes to before the
  report: it overlaps neither the trace file, the store, the index nor scratch, and is not in the
  workspace. The refusals and their order are those of
  [the paths of `build` and `artifacts`](#the-paths-of-build-and-artifacts).

<a id="the-consumer-check"></a>**The consumer check.** Who asks decides two things: which
exports it sees, and which layers it may reach.

| Consumer | Is | Sees | May reach |
|---|---|---|---|
| `--consumer PROJECT` | a project, for what its own targets would depend on: what a package of it installs | as a target of `PROJECT`: its own targets, and the exports that are visible to it | its own layer and the lower ones, as every dependency edge ([resolution](../../build-engine/docs/build-files.md#resolution-by-the-core)) |
| `--system-consumer PROJECT` | **a file of the system that lies in `PROJECT`** (HOMELAB-ADR-0010): what a test file of the project names | the same | **`foundation`, `system`, and the layer of `PROJECT` or a lower one** |
| `--outside-consumer NAME` | a file of the system that lies in no project: `NAME` is a name of no project of the workspace | public exports alone | `foundation` and `system` |

- **A file of the system is part of `system/` wherever it lies**: a test file of a
  `foundation` project names the runner, which is of `system`, and is not a dependency of
  its project on it. Being tested by a tool is no more a dependency on it than being built
  by it. The engine knows no test file: it is told which of the two rules applies.
- The check is made once the graph is resolved, before the store is opened and before any
  action is looked up or requested. Its refusals are `graph` errors and end the command.
- A target of `PROJECT` itself needs no export. A target of another project needs an export
  visible to `PROJECT`.
- The labels are checked in bytewise order, each in the order of the table.

| Case | Text after `error graph ` |
|---|---|
| no project of the workspace is named `PROJECT` | `unknown consumer project PROJECT` |
| a project of the workspace is named `NAME`, for `--outside-consumer` | `outside consumer NAME is a project` |
| the project of the label is unknown | `consumer PROJECT: unknown project OWNER in OWNER:TARGET` |
| the project has no such target | `consumer PROJECT: unknown target LABEL` |
| the target's project is in a layer that the consumer may not reach | `consumer PROJECT: dependency LABEL is in a higher layer (PACKAGE-PATH)` |
| the target is not exported | `consumer PROJECT: dependency LABEL is not exported` |
| the target is exported to its product, and `PROJECT` is of another | `consumer PROJECT: dependency LABEL has product visibility (PRODUCT, not PRODUCT)`, the product of the target then that of `PROJECT` |
| the same, for `--outside-consumer` | `consumer NAME: dependency LABEL has product visibility (PRODUCT)` |

**For `--outside-consumer`, `NAME` stands wherever a row writes `PROJECT`**: `consumer NAME:
unknown target LABEL`. It has no product, so the one text that names the consumer's product
has its own row.

The texts after `consumer PROJECT: ` are those that a target of `PROJECT` is refused with,
after its own label. Only the requested targets are checked for the consumer: the targets that
they link were checked for them when the graph was resolved, and the report lists none of their
artifacts.

**The build.** Steps 1 to 3 of [`build`](#build) apply unchanged, for the requested targets and
the targets they link: the same watch coverage, lookups, executions, validations and index
publications, the same lines on standard output (`hit`, `executed`, `failed`, `skipped`,
`rejected`) and the same trace. An action that the index holds is a hit: asking again for
artifacts that are built executes nothing.

**The report.** If every covered target succeeded, the engine publishes any export of a
requested target that is a selected source file and that the store lacks, as `build` does
before it restores, then writes the report to `--emit` and exits with status 0. No `output`
line is written.

- Every artifact that the report lists is in the store when the report exists.
- Any failure leaves no file at `--emit`: a failed, skipped or rejected action, an invalidated
  attempt, or a report that cannot be written whole or closed, which is removed. The exit
  status is then that of `build` in the same case. The command creates `--emit` itself or fails:
  a file that another program put there after the checks is neither replaced nor removed.
- The report of a workspace and of a set of labels does not depend on where the workspace, the
  store, the index or the report lie, nor on whether the actions ran or were hits.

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

- `evaluate` writes the workspace's declaration bundle to `--emit` (a new file). It
  [evaluates](../../build-engine/docs/build-files.md#from-a-workspace-to-declarations) every
  build file of the workspace and checks
  the declarations' name index, exports and layout; it does not resolve dependency edges or inputs.
- `summarize` writes the [graph summary](../../build-engine/docs/formats.md#graph-summary) of the
  workspace to `--emit`, a new file outside the workspace.
  It discovers and evaluates the packages, or reads `--declarations`, resolves inputs and edges
  and orders the graph as `build` does, then hashes every resolved input without storing it.
  It reads neither the catalog nor a toolchain root, and uses neither store, index nor scratch.
  Like `evaluate` and `affected`, it establishes no watch coverage: it describes the files as it
  read them.
  Any error leaves no file: a file that cannot be written whole or closed is removed, and a
  failing close is the `execution` error `close FILE: ` and the system's message. A file that
  exists at `--emit` is a `usage` error.
- `plan` discovers, measures and resolves watched inputs without executing tools or reading an
  index. For every action with known consumed references it prints `action LABEL ACTION-ID KEY`
  and writes the bytes to `DIR/PROJECT/TARGET/ACTION-ID.action`; otherwise it prints
  `pending LABEL ACTION-ID`. Source exports supply their real blob reference to covered consumers
  and do not emit action files. `--assume-output` supplies an action-produced export for use
  by consumers. There are no assumptions for internal outputs: an offline Rust test plan can
  emit `compile` (if its dependencies are known) but cannot emit `run`.
  A discovery action can be planned without its result, but the continuation is then reported as
  `pending LABEL ACTION-ID`, where `ACTION-ID` identifies the discovery action; this can follow
  an `action` line for the same ID. To expand discovery offline, supply the report's blob
  reference using `--assume-report LABEL ACTION-ID REF` and its existing `--store`, outside
  the workspace. The reference is an explicit assumption about the chosen action's result:
  the planner verifies the blob and checks the report, but does not check it against an index.
  When materializing an assumed report, the planner uses a private temporary directory next to
  `--emit-actions`, not under `--scratch`. The emit directory must not exist.
- `affected` prints `affected LABEL`, sorted bytewise, for every target that exists in only one
  workspace, whose declaration, resolved edges or resolved inputs (paths, executable flags,
  contents) differ, or that links an affected target in either workspace. `--product PRODUCT`
  filters the resulting report to targets of that product in either snapshot, including removed
  targets. The product must be declared in at least one snapshot. The command still compares
  both full graphs and uses neither the store nor the index. It evaluates both workspaces under
  the configuration, the base then the head, each with the language library and the modules of
  its own tree. It also compares [summaries](#affected-on-summaries).

### `affected` on summaries

`affected --base-summary FILE --head-summary FILE` compares two
[graph summaries](../../build-engine/docs/formats.md#graph-summary) instead of two workspaces,
each written by the engine of its own revision. It reads the two files and nothing else, and
takes no `--config`.

- `--base-summary` and `--head-summary` come together and exclude `--base`, `--head` and
  `--config`: any other combination is a `usage` error.
- The comparison gives the report of `affected` on the two workspaces: `affected LABEL`, sorted
  bytewise. A target is also affected when the implementation identity of its rule differs, which
  one engine that evaluates both workspaces cannot see.
- `--product PRODUCT` filters the report to the targets of that product in either summary. A
  product that neither `projects` list declares is the `graph` error `unknown product PRODUCT`.
- When either summary has another version than the one this engine writes, the first line of
  the report is `reason summary-format BASE HEAD`, the two versions in decimal, and every target
  of both summaries is reported affected, under the same `--product` filter. The exit status is
  `0`.
- A file that cannot be read, that is not a summary, or that does not decode is the `graph`
  error `FILE: MESSAGE`, the base before the head. Of a summary of another version only the
  header and the `projects` list are read: what follows them, even unreadable, changes nothing.

### `describe`

`describe` prints what the binary registers and the build vocabulary of the workspace, as
canonical data of the language, one map on each line of standard output:

1. the description of the native interface, as the language describes an interface
   (`Sexp_describe.interface`): `{:namespace "build.native" :natives [{:arities [1] :name
   "c-test"} …]}`;
2. one map for each registered rule, in bytewise order of rule names;
3. one map for each namespace of the product `build`, in bytewise order of namespace names, as
   the language describes a namespace (`Sexp_describe.namespace`): its public definitions with
   `:name`, `:macro`, `:doc`, `:arglists` and where they are defined. The `:source` of a
   definition is the [source name](../../build-engine/docs/build-files.md#evaluation) of its
   module, `LAYER/PROJECT/modules/…`, not a path: the output does not depend on where the
   workspace or an external project lies.

A rule map:

```
{:fields [FIELD …] :implementation "rust 1" :rule "rust-library" :toolchain "rust"}
```

- `:toolchain` is the name of the rule's toolchain, or `nil` for a rule without one.
- `:implementation` is the identity that [summaries](../../build-engine/docs/formats.md#graph-summary) record.
- `:fields` holds one map for each field, in bytewise order of names. All are required.

| Field of the schema | Field map |
|---|---|
| a string | `{:name "crate" :text TEXT :type :string}` |
| a keyword | `{:name "kind" :text TEXT :type :keyword}` |
| a list of strings | `{:name "flags" :order ORDER :text TEXT :type :strings}` |
| a list of sources | `{:name "srcs" :order :set :type :sources}` |
| a list of dependencies | `{:name "links" :order ORDER :type :dependencies}` |

`ORDER` is `:set`, `:sequence` (items may repeat) or `:unique-sequence`. `TEXT` says which
strings or keyword names are valid:

| `TEXT` | Valid |
|---|---|
| `{:kind :token}` | non-empty UTF-8 without NUL and whitespace |
| `{:kind :path}` | a path |
| `{:kind :leaf}` | a single path component |
| `{:kind :enum :values ["a" "b"]}` | one of the values, in the order of the schema |
| `{:kind :identifier :first "CHARS" :max N :rest "CHARS"}` | a first byte among `:first`, then bytes among `:rest`, at most `N` bytes |
| `{:kind :setting :first "CHARS" :max N :reserved ["a"] :rest "CHARS"}` | such an identifier that is not reserved, alone or followed by `="VALUE"` |

The keys of every map are printed in canonical order, whatever the order in this section.

- The namespaces of step 3 are the regular files `modules/**/*.sexp` of the projects of the
  product `build` in the [index](../../build-engine/docs/build-files.md#projects-and-the-index),
  the external ones included, whether a build file requires them or not and whatever their
  `:export`: `modules/a/b.sexp` is `build.a.b`. An entry that is no module is ignored: a
  symbolic link or a special file, a file with another suffix, a file or a directory whose name
  holds another `.`, which no namespace name maps to, and `modules/native.sexp`, which the
  engine's native namespace hides. A directory that cannot be read is a `graph` error. An index
  without a project of the product has no such line.
- Each namespace is loaded by an evaluation of its own, under the configured limits, as the
  engine's request, in the order of the output. The
  [resolver](../../build-engine/docs/build-files.md#resolver) finds it, and so refuses one that
  two projects hold; the requires that it writes are checked as those of any module.
- The first failure is reported as an evaluation
  [diagnostic](../../build-engine/docs/build-files.md#diagnostics) in which the module file takes
  the place of the build file, and nothing is printed: the last line of its chain is
  `evaluating MODULE-FILE`, and a refusal without location or a limit is the single line
  `MODULE-FILE: MESSAGE`.
- A `:doc` or an `:arglists` of a public definition that is not data, a function for example, is
  `evaluation-invalid`, `NAME: :doc must be data` or `NAME: :arglists must be data`, located at
  the definition: every line of the output reads back with the data profile.
- `describe` evaluates no build file beyond the first forms of the index, reads no catalog,
  starts no process and uses no store. It establishes no watch coverage.
- `describe` requires the three evaluation limits of the [configuration](#configuration), as
  every command that reads a first form does.
- The output is checked against the
  [tables of the reference](../../build-engine/docs/build-files.md#rules-and-fields): every rule
  and field of one is in the other.

## Errors and exit status

Errors are written to standard error as `error CODE TEXT`. Exit status `0` is success, `1` a
command failure, `2` a `usage` or `config` error.

The evaluation codes and their texts are those of the
[build file reference](../../build-engine/docs/build-files.md#diagnostics). The first line of a
located one is `error evaluation-CODE PATH:LINE:COLUMN: message`, and `error evaluation-CODE
PATH: message` without a position (a limit exceeded, for example); lines indented by two spaces
follow it and give the chain through calls, expansions and requires. `PATH` is absolute and may
name a module. Lines and columns are 1-based; a column counts Unicode scalar values, as the
language counts them. A missing configuration limit has no build file or position:
`error evaluation-limit-missing configuration requires every evaluation limit`.

| Code | When |
|---|---|
| `usage`, `config` | Command line or configuration. |
| `evaluation-limit-missing` | A limit is missing from the configuration. |
| `evaluation-time-limit`, `evaluation-memory-limit`, `evaluation-depth-limit`, `evaluation-syntax`, `evaluation-analysis`, `evaluation-load`, `evaluation-invalid`, `evaluation-runtime` | The evaluation [codes](../../build-engine/docs/build-files.md#diagnostics); the text names the build file or a module. |
| `graph` | Package, input or graph resolution, or a summary that `affected` cannot read. |
| `discovery` | An oversized or malformed discovery report, or dependencies the rule cannot resolve from it. |
| `execution` | A command failed, scratch could not be safely prepared, a declared output is missing, or a store operation failed for a reason other than object corruption (including failure to open an invalid store instance). |
| `toolchain` | A missing or malformed catalog, invalid toolchain selection, pin or glue file. |
| `inputs-changed` | A workspace or toolchain event or differing input measurement invalidated an attempt. |
| `watch-coverage-lost` | Watch coverage was lost; the attempt is invalid. |
| `index-corrupt`, `store-corrupt` | Detected corruption. |

## Test faults

`--test-fault` exists for the scenarios of the command line only.

- `watch-loss-after-request=N`: after the `N`th execution request returns, behave as if watch
  coverage had been lost.
- `index-kill=STEP:N`: at publication `N`, immediately after `STEP` (`written`, `synced` or
  `renamed`), terminate the process with `SIGKILL`.
