# Rule backends

The CLI explicitly registers the Rust and `files` backends. The same list supplies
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

It returns an ordered recipe of actions and maps each promised export, in order, to an action
output or a selected source path. An actionless recipe requires no toolchain; a recipe with
actions requires one. Each action selects sources and consumed slots and supplies an operation: ordered steps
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
Later, a discovery stage could read a validated output to expand the remainder of a recipe.
There is no discovery or dynamic action expansion in this contract.
