# homelab

A personal, self-hosted computing ecosystem: from its own storage, build, packaging and system
foundations up to the applications its owner uses every day. It succeeds the
[Nagaya](https://github.com/scorsi/nagaya) monorepo.

**Status: build and storage foundations.** The [build tool](./system/build-cli/README.md)
interprets build declarations, executes actions and reuses validated results from the
[content-addressed store](./foundation/content-addressed-store/README.md). The first
`hlab-build` from the bootstrap rebuilds both products, itself included, and the restored
engine rebuilds them again ([`handoff`](./system/build-systemtest/docs/cases.md#handoff)).
Decisions live on `adr`, documentation on `docs`, and acceptance evidence on `milestones`.

The [bootstrap](./bootstrap/README.md#build-the-bootstrap-chain) builds the first `hlab-build`.
Use it to build the manifests and check the [store](./foundation/content-addressed-store/README.md#build-and-check)
and the [build product](./system/build-cli/README.md#verification).
The [test command](./system/test-cli/docs/cli.md), `hlab-test run --config FILE` at the root of a
workspace, says whether its revision is good: it runs again what changed, and only that. A review
says whether a milestone is complete. Until the native tests are test runs, a build of each product
runs its native tests, and the suites of the harness are commands run by hand
([what a host needs](./system/test-cli/docs/host.md)). The bootstrap gives a first engine and tests
nothing.

## Layout

Projects live at `<layer>/<project>` (HOMELAB-ADR-0004). Layers, from lowest to highest, are
`foundation/`, `system/`, `infrastructure/` and `applications/`. A project never depends on a higher
layer. Anything a project installs on a host starts with `hlab-` (HOMELAB-ADR-0003).

| Layer | Project | Provides |
|---|---|---|
| `foundation/` | [`content-addressed-store`](./foundation/content-addressed-store/README.md) | An embedded library that stores immutable objects by the hash of their content, with its C ABI and OCaml binding. |
| `foundation/` | [`content-addressed-store-testkit`](./foundation/content-addressed-store-testkit/README.md) | A tool that drives the content-addressed store for tests. |
| `foundation/` | [`sexp-lang`](./foundation/sexp-lang/README.md) | The common language's reader, values and exact numbers, as an OCaml library with no host. |
| `system/` | [`build-cli`](./system/build-cli/README.md) | Assembles the build product components into the `hlab-build` command. |
| `system/` | [`build-engine`](./system/build-engine/README.md) | Defines rules and artifacts, resolves the graph, and plans, executes, validates and reuses actions. |
| `system/` | [`build-rules-c`](./system/build-rules-c/README.md) | Translates C ABI test declarations into artifact specifications and action recipes. |
| `system/` | [`build-rules-ocaml`](./system/build-rules-ocaml/README.md) | Translates OCaml declarations, including their C stubs, into artifact specifications and action recipes. |
| `system/` | [`build-rules-rust`](./system/build-rules-rust/README.md) | Translates Rust build declarations into artifact specifications and action recipes. |
| `system/` | [`build-systemtest`](./system/build-systemtest/README.md) | The system tests of the build product: scenarios, their namespaces and their fixtures; so far their description. |
| `system/` | [`build-testkit`](./system/build-testkit/README.md) | The compiled tooling of the build product that exists for tests: a relocatable witness program; so far its description. |
| `system/` | [`package-cli`](./system/package-cli/README.md) | Assembles the package product's library into the `hlab-package` command. |
| `system/` | [`package-manager`](./system/package-manager/README.md) | A library that declares packages, prepares candidates in a store and installs them into a root. |
| `system/` | [`package-systemtest`](./system/package-systemtest/README.md) | The system tests of the package product: scenarios, their namespaces and their fixtures. |
| `system/` | [`package-testkit`](./system/package-testkit/README.md) | The compiled tooling of the package product that exists for tests: a tool that reads and writes the package manager's store objects from the format document. |
| `system/` | [`test-backend-process`](./system/test-backend-process/README.md) | The `process` backend of tests: environments as directories of a run, commands as processes in namespaces of their own; so far its specification. |
| `system/` | [`test-testkit`](./system/test-testkit/README.md) | The compiled tooling of the test product that exists for tests: a tracer of system calls, and the checks that judge the product from outside; so far the frame of the checks. |
| `system/` | [`test-cli`](./system/test-cli/README.md) | Assembles the test product's libraries into the test command and the runner; so far its specification. |
| `system/` | [`test-engine`](./system/test-engine/README.md) | A library that plans, runs, supervises, classifies and records test runs, with the vocabulary of test files: supervised runs, the index of projects, test files, keys and the index of passes; planning and the request are specified only. |
| `system/` | [`test-runner`](./system/test-runner/README.md) | A library that executes one test of a scenario with the capabilities it asks for, and the contract of backends; so far its specification. |

Recipes for software from outside the monorepo live in `packages/<name>/`.
