# Rule backends

The CLI explicitly registers backends. Rust is the only production backend. The same list supplies
the declaration schemas for evaluation and bundle decoding, and the rule dispatch table for graph
resolution. Backends are not discovered at runtime.

A [backend](../core/rule.mli) identifies the sources, dependencies and toolchain named in each
declaration, and promises output [artifacts](../core/artifact.mli) with distinct leaf names. The
engine resolves source paths and target labels. The consuming backend checks the selected sources
and each dependency's promised artifacts, including inherited requirements, before any cache
lookup or execution.

An artifact specification describes its kind, role, optional ABI and expected executable flag.
In Rust, an rlib has the Rust-specific rlib kind and its crate name as its role; a static archive
has the static-archive kind and C ABI. The backend checks that the crate root is selected, rejects
incompatible kinds and ABIs, and rejects duplicate linked crate names. It never uses a file suffix
to decide how to link an artifact.

In dependency order, the engine lets each producer forward selected artifact requirements from
its own action. These references accompany its exports to the next consumer, but are still
outputs of their original producers: they are not published or looked up again as outputs of
the forwarding target. Multiple paths to the same `(producer, output name)` are deduplicated;
a direct link takes precedence over an inherited one. This is decided on output references in
the graph, not by comparing blobs that might not exist yet. Rust libraries forward rlibs;
Rust static archives do not forward them because they already include their linked Rust code.
The core walks the resolved graph once in dependency order without knowing which artifact
kinds any backend forwards.

The planner binds artifacts to blob references from validated results or plan assumptions by output
name on the original producer. Inherited references are required just like direct references:
the planner cannot emit an action with an unknown inherited output. The index format still
contains only name, executable flag and reference. For v1, the recorded or assumed executable
flag is used for materialization and keying.

A backend produces one action per target from resolved sources and bound dependency artifacts.
It supplies the canonical bytes and a [closed operation](../core/action.mli): a trace name,
ordered commands with explicit programs, arguments, working directories and streams, and paths
for the promised outputs. The planner computes the key, and the executor runs the commands
without consulting the rule. Rust still lowers to [action v1](formats.md#action); its test
operation contains both compile and run steps under one key. Multi-action planning and dependency
discovery are extensions to this boundary, not part of this contract.
