# Rule backends

The CLI explicitly registers the Rust, OCaml and `files` backends. The same list supplies
the declaration schemas for evaluation and bundle decoding, and the rule dispatch table for graph
resolution. Backends are not discovered at runtime.

A [backend](../core/rule.mli) identifies the sources, dependencies and any toolchain named in each
declaration, and promises output [artifacts](../core/artifact.mli) with distinct leaf names. The
engine resolves source paths and target labels. The consuming backend checks the selected sources
and each dependency's promised artifacts, including inherited requirements, before any cache
lookup or execution.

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
Rust libraries forward rlibs;
Rust static archives do not forward them because they already include their linked Rust code.
The core walks the resolved graph once in dependency order without knowing which artifact
kinds any backend forwards.

The planner binds artifacts to blob references on the original producer: from selected source bytes,
validated action results or explicit plan assumptions for action outputs. Inherited references are required just like direct
references: the planner cannot emit an action with an unknown inherited output. The index format
stores name, executable flag and reference; a build checks the recorded flag against the action's
output specification.

A backend receives named sets of resolved sources and the same dependency records in `check`
and `recipe`: an opaque mount slot, the artifact spec, the `Direct` or `Inherited` relation,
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
[action](../core/action.mli) and computing its [v2 key](formats.md#action).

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
[assumption interface](cli.md#other-commands).

## OCaml discovery

`ocaml-library` invokes the pinned `ocamlopt -depend -modules` with each selected path, relative to
the action directory and prefixed by `work/`. The report is its captured stdout, a cacheable
internal artifact. This is a syntactic scan of the declared sources only. A source edit that leaves
module names unchanged can change the action's key without changing the report's blob.

The backend requires exactly one record per source. It resolves a module name to the target's
declared `.mli`, or its `.ml` when no separate interface is declared. Each implementation also
requires its own explicit interface. The backend rejects duplicate unit definitions, names not
supplied by the target, its declared standard library or an explicit link, and cycles in this
source graph (the error shows a cycle). Standard library names are an explicit
[`#:stdlib` list](language.md#declaration-forms), not a directory scan at plan time. Linked module
names come from the dependencies' typed artifact roles.

This rule currently stops at discovery. It exposes the graph in dependency order through the
backend interface and temporarily exports the source defining each interface. It does not produce
compiled interfaces, objects or archives yet. The source graph is not a native compilation graph:
it does not express `.cmx` optimisation inputs or native link order.
