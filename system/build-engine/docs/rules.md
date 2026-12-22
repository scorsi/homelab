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
and each dependency's promised artifacts, including inherited requirements, before any cache
lookup or execution.

The backend fixes the toolchain its rules use: `rust` for `rust-*`, `ocaml` for `ocaml-*`, `c`
for `c-test`, and none for `files`. The planner takes the platform from that entry's `target` in
the [catalog](formats.md#toolchain-catalog), and passes it and the library inventory to the
recipe. Rust uses the same value for `--target` that the planner encodes in the action.

An artifact specification describes its kind, role, optional ABI and expected executable flag.
In Rust, an rlib has the Rust-specific rlib kind and its crate name as its role; a static archive
has the static-archive kind and C ABI. The backend checks that the crate root is selected, rejects
incompatible kinds and ABIs, and rejects duplicate linked crate names. It never uses a file suffix
to decide how to link an artifact.
The `files` rule can export provider-owned C headers as `Specific ("c", "header")` (ABI `c`).
That kind is independent of the compiler or language of either project and uses the existing
encoding for named artifact kinds.

In dependency order, the engine lets each producer forward selected artifact requirements from
its own action. These references accompany its exports to the next consumer, but are still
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
`#:stdlib-libraries '("unix")` fails during plan expansion, before the compiler builds units.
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
under the declared `#:archive` stem and role, in addition to its units. Both are artifacts;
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
ELF, avoiding incidental startup assembly names in the output. With `#:distribution 'none`,
the binary's only export is this executable, bound to the toolchain runtime's absolute paths.
An OCaml test caches the linked executable and runs it in a separate action with its declared
runtime files. In `#:executable 'internal` mode, only stdout and stderr are exported.
`#:executable 'restorable` also exports the same linked executable as `test`, so a black-box
check can use it without rebuilding it. A failed run leaves the successful link reusable.

For an `ocaml-test`, every name in `#:wrap-symbols` becomes one `-ccopt -Wl,--wrap=NAME`
pair in declared order. This redirects references to `NAME` to a test-provided `__wrap_NAME`,
which can call `__real_NAME`. Only C identifiers are accepted; the field cannot supply other
linker switches or shell text. It applies to the test link, not to any linked library or binary.

With `#:distribution 'relocatable`, the pinned OCaml launcher handles `--hlab-link-distribution`
in the same link action. The backend adds `-ccopt -Wl,--no-dynamic-linker`; the Zig driver omits
its usual absolute interpreter and search path. With `NAME` set by `#:output`, the action exports
five sibling regular files:

| Output | Executable | Contents |
|---|---|---|
| `NAME` | Yes | POSIX shell launcher generated by the backend and passed as a literal action argument |
| `NAME-real` | No | Stripped ELF with no `PT_INTERP`, `RPATH` or `RUNPATH` |
| `ld-linux-x86-64.so.2` | Yes | The pinned glibc loader |
| `libc.so.6`, `libm.so.6` | No | The pinned shared libraries |

The toolchain launcher copies the runtime out of its installer-vouched glibc component. The
executor publishes those bytes as declared action outputs, without reading the installed
runtime tree as an engine input. Restore and move the five files together with their names
intact, and invoke `NAME` on x86-64 Linux with `/bin/sh`. It locates its siblings using `$0`,
checks they exist, and clears `LD_LIBRARY_PATH`, `LD_AUDIT` and `LD_PRELOAD` before invoking
the bundled loader. The loader bypasses its cache and hardware-capability subdirectory selection
and expands the literal `$ORIGIN` to the ELF's directory. It splits a library search list at
`:` and `;` before expanding `$ORIGIN`; an absolute directory passed as the list itself would
not preserve those characters. The launcher preserves `argv[0]` and the argument vector.
This bundle does not provide any other shared libraries or sandbox the running program.
Rust binaries and the bootstrap seed are unchanged.

## OCaml C stubs

An `ocaml-library` or `ocaml-test` selects its own `#:c-stubs`. The pinned `ocaml` launcher
implements `--hlab-cc` with `zig cc` and the C headers in its own distribution. There is no
runtime or planning probe for the OCaml include directory. Each stub compile action selects
just one C source and the C header artifacts supplied by the target's `#:links`, passing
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
