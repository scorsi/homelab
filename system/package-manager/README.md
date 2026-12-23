# package-manager

Declares what is installed together, prepares candidates in a store and installs them into a root.

The project is the whole product `package` (PACKAGE-ADR-0001). It holds the package host, which
evaluates [package files](docs/package-files.md) written in the
[common language](../../foundation/sexp-lang/README.md); the package vocabulary, the namespaces
`package.*` under [`modules/`](modules/); the [node formats](docs/formats.md) of packages and
candidates; [installation](docs/installation.md); and the executable `hlab-package`.

`hlab-package` contains no build engine and no rule backend. To [prepare a
candidate](docs/candidates.md) it runs `hlab-build`, named explicitly, as a process: the engine
checks the referenced targets on behalf of the package file's project, builds what is missing
and writes an [artifact report](../build-engine/docs/formats.md#artifact-report). To install, it
reads a [content-addressed store](../../foundation/content-addressed-store/README.md) and nothing
else.

- [`docs/cli.md`](docs/cli.md): the commands `candidate` and `install`, the configuration,
  diagnostics and exit statuses.
- [`docs/package-files.md`](docs/package-files.md): package files, the index of projects, the
  resolver, the native interface `package.native`, `defpackage` and the vocabulary.
- [`docs/candidates.md`](docs/candidates.md): how a candidate is prepared, check by check.
- [`docs/installation.md`](docs/installation.md): how a candidate is installed.
- [`docs/formats.md`](docs/formats.md): the package node and the candidate node, with their
  known-answer vectors.

## Layout

| Path | Holds |
|---|---|
| `build.sexp` | The build file: project `package-manager`, product `package`. |
| `modules/` | The namespaces `package.*`: `modules/core.sexp` is `package.core`. |
| `src/` | The OCaml library: every module but the command line, with the C stubs `src/*_stubs.c`. |
| `bin/` | The command line of `hlab-package`. |
| `tests/` | Tests, their corpus and the known-answer vectors under `tests/vectors/`. |

Targets:

| Target | Rule | Provides |
|---|---|---|
| `library` | `ocaml-library` | The modules of `src/`. Not exported. |
| `hlab-package` | `ocaml-binary`, `:distribution :relocatable` | The executable and its four sibling runtime files. Not exported. |
| tests | `ocaml-test` | One target for each suite, named in [the tests](#tests). |

What the library links, and nothing else:

| Label | Why |
|---|---|
| `sexp-lang:library` | The reader and the evaluator of the common language. |
| `content-addressed-store:ocaml-binding` | The OCaml binding of the store's C ABI: `Store`, `Cas_ref`, `Blake3_digest`. |

A program that contains the library also links `content-addressed-store:archive`, the store
itself, with the C linker flags that a Rust static archive needs. The library links no target of
the product `build`: the engine is reached through its command line only.

The library has C stubs of its own, for what the OCaml standard library does not give: the
monotonic clock, for the time limit of an evaluation; the opening of a regular file without
following a link, for build files, package files and modules; `renameat2(RENAME_NOREPLACE)`, for
the rename that publishes an installed root; the system's number of the signal that ended a
process; and the calls on the entries of an open directory (`openat`, `getdents64`, `fstatat`,
`fchmodat`, `unlinkat`, `renameat2`), which reach an entry whatever the length of its path and
report an error of a read, which `readdir` of the OCaml library takes for the end.

## Modules

The interfaces in `src/` are the contract that the tests are written against.

| Module | Role |
|---|---|
| [`Package_declaration`](src/package_declaration.mli) | Normalized package declarations and the one checker of their fields. |
| [`Package_native`](src/package_native.mli) | The native interface `package.native` and package values. |
| [`Package_host`](src/package_host.mli) | The index of projects, the resolver, the evaluation of a package file, the collection and the diagnostics. |
| [`Project_index`](src/project_index.mli) | The index of projects, for `Package_host`. |
| [`Namespace_resolver`](src/namespace_resolver.mli) | The resolver of namespaces, their visibility and layers, for `Package_host`. |
| [`Staging`](src/staging.mli) | Private directories: their creation and removal. |
| [`Directory`](src/directory.mli) | Open directories: reading, moving and removing what they hold, without paths. |
| [`Location`](src/location.mli) | Whether a place lies inside another. |
| [`Linux_calls`](src/linux_calls.mli) | The C stubs. |
| [`Wire_reader`](src/wire_reader.mli) | The integers, texts and lists that the two decoders read. |
| [`Tree_layout`](src/tree_layout.mli) | What the paths of the files of one tree, and of the trees of one root, may be. |
| [`Artifact_report`](src/artifact_report.mli) | The decoder of the engine's artifact report. |
| [`Package_node`](src/package_node.mli) | The encoders and the decoders of package and candidate nodes. |
| [`Candidate_plan`](src/candidate_plan.mli) | The package graph, the layout of each package tree and every check of a candidate, without a store. |
| [`Candidate`](src/candidate.mli) | The preparation of a candidate: evaluation, the runs of `hlab-build`, the writes into the store. |
| [`Installation`](src/installation.mli) | The installation of a candidate from a store. |

## Tests

The suites are written from the documents and the interfaces above, not from the
implementation.

| Suite | Checks |
|---|---|
| node formats | Encoders and decoders against the [known-answer vectors](docs/formats.md#known-answer-vectors), and every refusal of the decoders. |
| native interface | The conformance corpus of [`package.native`](docs/package-files.md#conformance-tests). |
| package host | The index, the resolver, visibility and layers, the collection and the diagnostics, on workspaces that the suite writes. |
| artifact report | The decoder, on reports built by hand from the [format](../build-engine/docs/formats.md#artifact-report). |
| candidate plan | Every refusal of [candidates](docs/candidates.md#checks) on declarations and reports built by hand. |
| installation | [Installation](docs/installation.md) against stores that the suite fills through the binding. |
| acceptance | The command line of `hlab-package` with a real `hlab-build`, the acceptance criteria of the milestone included. |
