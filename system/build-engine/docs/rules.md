# Rule backends

The CLI explicitly registers the Rust, OCaml, C and `files` backends. The same list supplies
the declaration schemas for evaluation and bundle decoding, and the rule dispatch table for graph
resolution. Backends are not discovered at runtime.

Each backend declares the identity of its implementation, such as `rust 1`. Registration refuses
a malformed one. [Graph summaries](formats.md#graph-summary) record it for each target, and that
section says when to raise its version. It enters no action key.

A [backend](../src/rule.mli) identifies the sources and dependencies in each declaration and
promises output [artifacts](../src/artifact.mli) with distinct leaf names. The
engine resolves source paths and target labels. The consuming backend checks the selected sources
and each dependency's promised artifacts, including inherited ones, before any cache
lookup or execution.

The backend fixes the toolchain its rules use: `rust` for `rust-*`, `ocaml` for `ocaml-*`, `c`
for `c-test`, and none for `files`. The planner takes the platform from that entry's `target` in
the [catalog](formats.md#toolchain-catalog), and passes it and the library inventory to the
recipe. Rust uses the same value for `--target` that the planner encodes in the action.

An artifact specification describes its kind, role, optional ABI and expected executable flag,
and states its [runtime requirements](#runtime-requirements).
In Rust, an rlib has the Rust-specific rlib kind and its crate name as its role; a static archive
has the static-archive kind and C ABI. The backend checks that the crate root is selected, rejects
incompatible kinds and ABIs, and rejects duplicate linked crate names. It never uses a file suffix
to decide how to link an artifact.
The `files` rule exports each selected file under its base name, not executable, with the
declared role. `:kind` gives the kind and the ABI:

| `:kind` | Kind | Encoded as | ABI |
|---|---|---|---|
| `:c-header` | `Specific ("c", "header")` | `4`, `c`, `header` | `c` |
| `:data` | `Specific ("files", "data")` | `4`, `files`, `data` | Absent |

Both use the existing encoding for named artifact kinds, the tag `4` of an
[action](formats.md#action) and of an [artifact report](formats.md#artifact-report), followed
by the owner and the kind name. A C header is provider-owned, and its kind is independent of the
compiler or language of either project. A data artifact is a plain file of which the engine says
nothing more: no backend accepts it as a dependency, so a target that links one is refused by the
`check` of its own rule.

In dependency order, the engine lets each producer forward selected artifacts that its own
actions consume. These references accompany its exports to the next consumer, but are still
outputs of their original producers: they are not published or looked up again as outputs of
the forwarding target. Direct dependencies come first in declared order, with each producer's
exports in output-name order. The core then visits each direct dependency in that same order
and appends its forwarded list in order. Each forwarded list is the subset selected by the
backend from its own direct-then-inherited list. Multiple paths to the same `(producer, output name)`
keep only the first occurrence; a direct link takes precedence over an inherited one. This is
decided on output references in the graph, not by comparing blobs that might not exist yet.
Cross-project links must name a visible project export. For inherited artifacts the core checks
visibility against the original producer's export, never against the forwarding target.
Rust libraries forward rlibs;
Rust static archives do not forward them because they already include their linked Rust code.
The core walks the resolved graph once in dependency order without knowing which artifact
kinds any backend forwards.

The planner binds artifacts to blob references on the original producer: from selected source bytes,
validated action results or explicit plan assumptions for action outputs. Inherited references are required just like direct
references: the planner cannot emit an action with an unknown inherited output. The index format
stores name, executable flag and reference; a build checks the recorded flag against the action's
output specification.

A backend promises its exports from the resolved sources. Its `check` and `recipe` hooks
receive those same sources and dependency records: an opaque mount slot, the artifact spec,
the `Direct` or `Inherited` relation,
and the original producer label for diagnostics. A directly linked target must export at least
one artifact. The core assigns the mount under `work/_outputs` using the relation and the
artifact's role (a leaf component for consumed artifacts) and name, not the producer label.
Backends can get the mount file and directory for command arguments but do not infer artifact
semantics from them.

It returns ordered stages: `Emit` adds ordinary actions, `Finish` maps each promised export,
in order, to an action output or a selected source path, and `Discover` emits one action and
suspends planning for the target until its named report output has been read. An actionless recipe
requires no toolchain; a recipe with actions requires one. Each action selects sources and consumed
slots and supplies an operation: ordered steps
with explicit programs, arguments, working directories and streams, plus specs and locations for
its outputs. The backend supplies no encoder or content identities. The planner resolves slots
from dependencies and from validated earlier actions of the same target before closing the
[action](../src/action.mli) and computing its [v2 key](formats.md#action).

A source export is hashed without writing to the store. A consumer keys its action on the
declared mount and blob reference, just as for generated artifacts. On a miss the engine puts
the source blob in the store and checks the published reference before execution, and validates
it alongside the consumer's other sources. Requested source exports are also published when
restoring `--out`; neither case creates an action or index entry for the source export itself.

Lookup, execution, validation and index publication are separate for each action. Rust tests
compile an internal executable then run it by its blob reference; only the run's logs are exported.
A discovery action follows the same path through the index and executor. The planner materializes
the verified report blob outside the action directory and passes at most 1 MiB of bytes to the
backend's pure continuation. The planner checks the same action and export contracts after expansion.
An invalid report is an error on either path: even an indexed, valid CAS artifact can be rejected by
the continuation. Expansion can add actions of the same target, but cannot select new workspace
inputs or add target edges. `plan` does not run discovery; see its
[assumption interface](../../build-cli/docs/cli.md#other-commands).

## Runtime requirements

A specification states what its artifact needs where it runs, beyond its own bytes. A
requirement has one source: the backend that promises the artifact. The backend derives it from
the declaration and from its own implementation, as it derives the rest of the specification.
No schema has a field for it and no build file writes one. There is no default: every
specification states its list, an empty one included.

| [Requirement](../src/artifact.mli) | Meaning |
|---|---|
| `Beside NAME` | The export `NAME` of the artifact's own target is in the directory that holds the artifact, under that name, with its bytes and its executable flag. |
| `Capability {name; path}` | The platform provides, at the absolute path `path`, what the capability `name` denotes. |

- `Beside` names another export of the same target by its output name: never the artifact
  itself, an internal output or an output of another target. It says nothing of the file name of
  the artifact. A list is complete in itself: it names every export that the artifact needs
  beside it, and does not rely on the lists of those exports.
- A capability name is a name, `[a-z][a-z0-9-]{0,63}`. The engine defines the names, in
  `Artifact`, so that everything that links the engine writes the same token: a rules project
  never defines one, and depends on no other rules project for one. The engine checks the syntax
  of a name, not that it is defined.

  | Name | Constant | Denotes |
  |---|---|---|
  | `posix-shell` | `Artifact.posix_shell` | An executable that implements the POSIX `sh` utility. |

- A capability path is `/` followed by a relative path: valid UTF-8 without NUL, with no empty,
  `.` or `..` component. `/` alone and a final `/` are refused.
- **Canonical order.** `Beside` requirements come first, in bytewise order of names, then
  capabilities in bytewise order of names, then of paths (`Artifact.compare_requirement`). A list
  is strictly ascending, so nothing repeats and equal promises are equal values.
- An empty list says that the backend promises no requirement, not that the artifact runs
  anywhere. An executable that a backend binds to the absolute paths of its toolchain's runtime
  states none: a toolchain is neither an output of the target nor a capability of the platform.

**What the backends state.** Only the launcher of an OCaml
[relocatable distribution](#ocaml-archives-links-and-tests) has requirements.

| Backend | Artifacts | Requirements |
|---|---|---|
| `files` | Every export | None |
| Rust | Every export (rlib, static archive, executable, logs) and the internal test executable | None |
| C | `stderr`, `stdout`, `test` | None |
| OCaml | The launcher `NAME` of an `ocaml-binary` with `:distribution :relocatable` | `Beside` each of `NAME-real`, `ld-linux-x86-64.so.2`, `libc.so.6` and `libm.so.6`; `Capability {name = "posix-shell"; path = "/bin/sh"}` |
| OCaml | Every other export and every internal output | None |

**Validation.** The engine core checks the requirements of every export where it checks the
output names, once these are accepted, when the graph is resolved: for every target of the
workspace, requested or not, before any `check` hook, cache lookup or action. The first export
of a target, in output-name order, whose list is refused is the `graph` error

```
LABEL: invalid requirements of NAME from rule RULE: REASON
```

where `NAME` is the output name of the artifact. `REASON` is the first of these, texts in
double quotes being printed as OCaml's `%S` prints them (`Artifact.check_requirements`):

1. for each requirement, in the order of the list:
   - `beside "N" is the artifact itself`;
   - `beside "N" is not an export of the target`;
   - `invalid capability name "N"`;
   - `invalid path "P" of capability N`, the name being valid;
2. `REQUIREMENT is repeated`, for the first requirement equal to an earlier one;
3. `REQUIREMENT is out of order`, for the first requirement that precedes its predecessor in
   the canonical order.

`REQUIREMENT` is `beside "N"` or `capability N at "P"`.

**In a recipe.** An output is one output name of one action, the slot `ACTION/NAME`: two actions
of a target may have outputs of the same name. Among the outputs of a target's actions, only
those that `Finish` lists for an export state requirements, and each has the specification of
its promise. An internal output states none, even under the name and with the specification of
a promise. The planner checks this at two moments. Each refusal is a `graph` error that ends
the command.

1. **When an action is validated**, with the other actions that become known up to the next
   `Discover` or `Finish`, and before any of them runs. An output that states requirements must
   have the specification of the promise of its name: it is equal to the export of the target
   that has its output name. Any other is `LABEL: ACTION: output NAME states requirements that
   the target does not promise`. Whether the slot will be exported is not known for every action
   at this moment, and is not checked. The outputs of an action are checked in the order it lists
   them, each for a repeated name first (`LABEL: ACTION: duplicate output NAME`).
2. **At `Finish`**, where the exported slots are known, after its other checks. Among these, for
   each export in order: that its slot exists (`LABEL: unknown exported slot ACTION/NAME`) and
   that the slot's specification is the promise, requirements included (`LABEL: action outputs
   differ from promised exports`). Then every output that states requirements, of every action
   of the target and of whichever stage, must be a slot that `Finish` lists. The first other one,
   in bytewise order of action IDs, then of output names, is `LABEL: ACTION: internal output
   NAME states requirements`.

The second check is made before any action that became known with that `Finish` runs. An action
that precedes a `Discover` runs before the `Finish` that the continuation returns exists: when
one of its outputs passes the first check and fails the second, that action and those of the
stages before that `Finish` may have executed and been indexed already. Their index entries
remain and are valid, since no entry holds a requirement. The target is refused all the same:
none of its exports is bound and nothing is restored. `plan` makes the same checks; for a target
that it leaves `pending` at a `Discover`, it has made the first only.

Every list that the artifact of an export carries was therefore checked against the exports of
its target, and no other output of an accepted recipe carries one.

**Reading.** Requirements are read from artifact specifications, wherever the engine gives one:
the exports of a node of the resolved graph, the dependency records that a backend's hooks
receive, and the artifacts that a build binds. The artifact bound for an export has the
specification of the graph, whether its action ran, was found in the index or is a selected
source; an output that `plan` assumes differs at most by its recorded executable flag. An
[index entry](formats.md#index-entry) holds names, executable flags and references
only: a hit binds them to the specifications that the running engine resolved, so an entry
published before a backend changed its requirements yields the new ones. A forwarded artifact
keeps its specification: its `Beside` requirements name exports of its original producer, which
the consumer of an inherited artifact receives only if they were forwarded too. One command
writes requirements: [`artifacts`](../../build-cli/docs/cli.md#artifacts) lists, in its
[report](formats.md#artifact-report), the specifications of the exports of the targets it was
asked for, requirements included, so that a program that does not link the engine reads them.
No other normal output lists them: the other texts of the engine that name a requirement are
the diagnostics above, for a list that it refuses. `describe` prints what the binary registers,
and requirements belong to the resolved graph of a workspace.

**Action keys.** Requirements never enter an action key, that of the action that produces the
artifact or that of an action that consumes it.

- **Outputs.** The [action](formats.md#action) encodes the other fields of each output's
  specification and nothing of its requirements: two actions that differ only in the
  requirements of their outputs have the same bytes and the same key.
- **Consumed artifacts.** The engine encodes a consumed artifact as its mount path, its
  executable flag and its reference (`file`), and assigns the mount from its relation, role and
  name: nothing that the engine encodes for a consumer depends on the requirements of what it
  consumes, direct or inherited.
- **Obligation of a backend.** A backend derives nothing that an action encodes from the
  requirements of the artifacts its target consumes. Its `recipe` returns the same stages, and
  its `forward` selects the same artifacts, whatever requirements the dependency specifications
  state: no step, argument, path, consumed slot, output or exported slot depends on them. Its
  `check` encodes nothing, and may read them. **The engine does not enforce this obligation**:
  a hook is code of the binary, and the engine cannot tell what an argument was computed from.
  A backend that breaks it gives a consumer a key that changes with what its producers state.
  The `files`, Rust, OCaml and C backends read the requirements of no dependency.

With backends that meet the obligation, for one workspace, configuration and scratch path, an
engine reports the same key for every action, of producers and of consumers, whatever its
backends state as requirements. The [known-answer vectors](formats.md#known-answer-vectors)
do not change, and a result indexed before a change of requirements is a hit after it.

**Comparing revisions.** The [graph summary](formats.md#graph-summary) does not hold
requirements, and its format does not change. The entry of a target is written from its label,
the identity of its rule's implementation, its rule, its declared fields, its resolved
dependencies and its inputs, and from no artifact specification: its bytes do not depend on the
requirements of the target's exports or of its dependencies', nor on whether a list is empty.
For one workspace, two engines whose backends differ only in the requirements they state write
the same summary when their implementation identities are equal, and summaries that differ by
those identities alone when they are not. Requirements are a function of what a target's entry
already records: its normalized declaration, its resolved source paths and the identity of its
rule's implementation. A backend that changes the requirements it derives raises its version,
as for any change to its exports, and `affected` on two summaries then reports every target of
that backend's rules, with their dependents. Recording the lists would state twice what the
identity already covers, and no other part of a specification is recorded. Stating requirements
raises the OCaml backend to `ocaml 2` and no other, since an empty list adds nothing to what the
others derived. The summary of a workspace changes by that identity alone, in the entries of its
`ocaml-*` targets.

The kind `data` raises the `files` backend to `files 2`: the backend accepts a declaration that it
refused and derives exports of a new kind from it. What it derives from `:c-header` is the same.

## OCaml discovery and compilation

`ocaml-library` invokes the pinned `ocamlopt -depend -modules` with each selected path, relative to
the action directory and prefixed by `work/`. The report is its captured stdout, a cacheable
internal artifact. This is a syntactic scan of the declared sources only. A source edit that leaves
module names unchanged can change the action's key without changing the report's blob.

The backend requires exactly one record per source. It resolves a module name to the target's
declared `.mli`, or its `.ml` when no separate interface is declared. Each implementation also
requires its own explicit interface. The backend rejects duplicate unit definitions, names not
supplied by the target, its declared standard library or an explicit link, and dependency
cycles (the error shows a cycle). Module inventories come from the selected
[toolchain catalog](formats.md#toolchain-catalog), not a directory scan. The base `stdlib`
is always available. A report that names `Unix` or `UnixLabels` without
`:stdlib-libraries ["unix"]` fails during plan expansion, before the compiler builds units.
The backend adds `-I +unix` for those imports when `unix` is enabled. Linked module names
come from the dependencies' typed artifact roles.

The backend expands the report into separate `ocamlopt -c` actions, ordered by their
prerequisites. Each mounts only the source it compiles and the required compiled inputs,
not the workspace tree and not every module in a linked target.

| Source | Exported outputs (artifact kind under `ocaml`) |
|---|---|
| `.mli` | `.cmi` (`cmi`) |
| `.ml` with an `.mli` | `.cmx` (`cmx` or `opaque-cmx`), `.o` (`object`) |
| `.ml` without an `.mli` | `.cmi`, `.cmx`, `.o` |

Artifacts carry the module name as their role, independent of the target's name or source
directory. A consumer reads the `.cmi` of each referenced module. It also gets the CMIs
reachable through local interfaces: for example, a consumer of `A.t` may need to resolve its
definition in `Types.cmi` without writing `Types` in its own source. This type closure is
conservative for inferred interfaces; discovery does not inspect typed signatures. When using
a directly linked module, a compile action mounts the available interface closure, including
sibling CMIs and inherited CMIs forwarded by OCaml libraries. An inherited module's CMI can
satisfy a lookup through a signature, but the module cannot be named by the source unless
linked directly. CMXs are never added through this conservative interface closure.

An implementation also consumes the `.cmx` of each module named in its own report, unless the
**producer** uses `-opaque`. Interface actions do not consume CMXs. With the normal OCaml
native behaviour, inlining can change the consumer's `.cmx` or `.o` without a change to the
producer's `.cmi`. Passing `-opaque` applies to the target's own compilation and advertises
its CMXs as opaque; it does not prevent its implementations from using CMXs of non-opaque
linked producers. The backend checks the native edges separately, since two implementations
can require each other's CMXs even if their interfaces are acyclic. Consumers key their actions
on the mounted artifact bytes, not on their producer's action keys.

For a paired `.ml`, the backend places the compiled interface next to the source under
`work/` and uses `-intf-suffix .cmi`. The compiler sees the compiled interface both as the
marker that an interface exists and as the signature it must check; the action does not need
the `.mli` text. Other consumed artifacts are mounted under `work/_outputs/`, which is outside
the namespace of declared source paths. Arguments and output paths are relative to the action
directory.

Implementation actions pass `-S` to give the assembler a stable input file name rather than a
random `camlasm` name. The `.s` is an intermediate, not a result. Identical inputs reproduce
the same bytes at the same keyed scratch root, with or without `-g` on the pinned compiler.
This does not promise relocation: the assembler may still embed the working directory. Comment
edits can still change location metadata; consumers hit only if their inputs stay identical.

## OCaml archives, links and tests

An `ocaml-library` runs `ocamlopt -a` as a separate action. The action mounts its own CMXs and
their paired objects in module directories. It passes the CMXs in the local implementation
dependency order, including for opaque units: opacity does not remove initialisation dependencies.
The installed OCaml archiver shim sends native archiving to the pinned `zig ar`. The library
exports a `.cmxa` (`Specific ("ocaml", "cmxa")`) and its sibling `.a` (`Specific ("ocaml", "archive")`)
under the declared `:archive` stem and role, in addition to its units. Both are artifacts;
the `.a` is not a standalone C ABI archive.

An `ocaml-binary` or `ocaml-test` has a separate native link action. It mounts both files
of each declared OCaml archive, passing only the `.cmxa` positionally; the compiler opens the
sibling `.a`. It also passes declared C ABI static archives and any test-local stub objects positionally.
The backend preserves the declared direct dependency sequence in the compiler arguments.
The explicitly listed toolchain libraries, such as `unix.cmxa` from `+unix`, precede them;
the target's own CMXs follow in their implementation dependency order. Explicit C linker
flags are passed as `-cclib` arguments in their declared order. An inherited CMX or CMI is not
an archive position. The caller lists native dependencies in the order required by the
compiler and linker, including libraries needed at initialisation by a linked archive.

`ocamlopt` passes the final native link to the pinned Zig driver. These executables use
the toolchain's pinned loader and shared libraries. The action uses `-ccopt -s` to strip the
ELF, avoiding incidental startup assembly names in the output. With `:distribution :none`,
the binary's only export is this executable, bound to the toolchain runtime's absolute paths.
An OCaml test caches the linked executable and runs it in a separate action with its declared
runtime files. In `:executable :internal` mode, only stdout and stderr are exported.
`:executable :restorable` also exports the same linked executable as `test`, so a black-box
check can use it without rebuilding it. A failed run leaves the successful link reusable.

For an `ocaml-test`, every name in `:wrap-symbols` becomes one `-ccopt -Wl,--wrap=NAME`
pair in declared order. This redirects references to `NAME` to a test-provided `__wrap_NAME`,
which can call `__real_NAME`. Only C identifiers are accepted; the field cannot supply other
linker switches or shell text. It applies to the test link, not to any linked library or binary.

With `:distribution :relocatable`, the pinned OCaml launcher handles `--hlab-link-distribution`
in the same link action. The backend adds `-ccopt -Wl,--no-dynamic-linker`; the Zig driver omits
its usual absolute interpreter and search path. With `NAME` set by `:output`, the action exports
five sibling regular files:

| Output | Executable | Contents | [Requirements](#runtime-requirements) |
|---|---|---|---|
| `NAME` | Yes | POSIX shell launcher generated by the backend and passed as a literal action argument | The four other files beside it; `posix-shell` at `/bin/sh` |
| `NAME-real` | No | Stripped ELF with no `PT_INTERP`, `RPATH` or `RUNPATH` | None |
| `ld-linux-x86-64.so.2` | Yes | The pinned glibc loader | None |
| `libc.so.6`, `libm.so.6` | No | The pinned shared libraries | None |

The launcher's list is `Beside` each of the four other output names, in bytewise order, which
depends on `NAME`, then `Capability {name = "posix-shell"; path = "/bin/sh"}`. The backend
derives it from `:distribution :relocatable` and from the script it generates: the declaration
names neither the files nor the shell. The launcher is the only file of the five that is
started. It is run by `/bin/sh`, and exits with status 1, naming the file, when one of the four
others is not beside it. The four others state nothing: `NAME-real` is not executable and has no
interpreter, the loader is started by the launcher alone, and the shared libraries are loaded by
that loader from the search path the launcher gives it. What they need of one another is what
the launcher needs of them, and is stated once.

The specifications of an `ocaml-binary`'s exports also promise the following, `NAME` being the
value of `:output` in either distribution. A kind is given as the
[artifact report](formats.md#artifact-report) encodes it: its [tag](formats.md#action) and, for
tag `4`, its owner and kind name. No export of the OCaml backend, of any of its rules, states an
ABI.

| `:distribution` | Output | Kind | Role | ABI | Executable |
|---|---|---|---|---|---|
| `:none` | `NAME` | `1` (executable) | `NAME` | Absent | Yes |
| `:relocatable` | `NAME` | `1` (executable) | `NAME` | Absent | Yes |
| `:relocatable` | `NAME-real` | `4`, `ocaml`, `distribution-elf` | `NAME` | Absent | No |
| `:relocatable` | `ld-linux-x86-64.so.2` | `4`, `ocaml`, `distribution-runtime` | `ld-linux-x86-64.so.2` | Absent | Yes |
| `:relocatable` | `libc.so.6` | `4`, `ocaml`, `distribution-runtime` | `libc.so.6` | Absent | No |
| `:relocatable` | `libm.so.6` | `4`, `ocaml`, `distribution-runtime` | `libm.so.6` | Absent | No |

The toolchain launcher copies the runtime out of its installer-vouched glibc component. The
executor publishes those bytes as declared action outputs, without reading the installed
runtime tree as an engine input. Restore and move the five files together with their names
intact, and invoke `NAME` on x86-64 Linux with `/bin/sh`. It locates its siblings using `$0`,
checks they exist, and clears `LD_LIBRARY_PATH`, `LD_AUDIT` and `LD_PRELOAD` before invoking
the bundled loader. It looks for its siblings in the directory of the path it was invoked by,
not in that of the file itself. Invoked through a symbolic link that lies in another directory,
it looks beside the link: it runs when the four files are there too under their names, and
otherwise exits with status 1 after naming the first one it misses, in the order loader,
`libc.so.6`, `libm.so.6`, `NAME-real`, as in `LINK: missing distribution file:
ld-linux-x86-64.so.2`. It runs `[` at every start and `printf` to report a missing file, and
sets no `PATH`: a shell that does not build them in looks them up on the caller's. The
requirements do not state these two limits. The loader bypasses its cache and
hardware-capability subdirectory selection
and expands the literal `$ORIGIN` to the ELF's directory. It splits a library search list at
`:` and `;` before expanding `$ORIGIN`; an absolute directory passed as the list itself would
not preserve those characters. The launcher preserves `argv[0]` and the argument vector.
This bundle does not provide any other shared libraries or sandbox the running program.
Rust binaries and the bootstrap seed are unchanged.

## OCaml C stubs

An `ocaml-library` or `ocaml-test` selects its own `:c-stubs`. The pinned `ocaml` launcher
implements `--hlab-cc` with `zig cc` and the C headers in its own distribution. There is no
runtime or planning probe for the OCaml include directory. Each stub compile action selects
just one C source and the C header artifacts supplied by the target's `:links`, passing
their mount directories as `-I` arguments. It does not look in a provider's source directory.

Stub objects are internal to their target. A library's archive action appends them to its
native `.a` with pinned `zig ar`, after `ocamlopt -a`. The companion `.cmxa` needs no extra
stub paths or link flags. A binary links the library as before; a test links any
test-local objects directly. A header edit that leaves the stub object's bytes unchanged
does not invalidate the archive or link.

## C ABI tests

`c-test` is for C ABI callers. Its `c` toolchain invokes pinned `zig cc` and binds the
executable to the pinned glibc runtime. The `compile` action compiles and links the sources,
with mounted headers and C ABI static archives. Archives are passed in declared order after
the sources, followed by the declared C linker flags. The `run` action mounts the executable
and invokes it without arguments, in a fresh writable `work/` directory. Success exports
`stderr`, `stdout` and `test`; the executable can be restored for a black-box replay. A failing
run does not invalidate a successful compilation.
