# Homelab architecture decisions

This orphan branch, `adr`, holds the homelab's architecture decision records until the dedicated ADR
service exists. Naming, ownership and lifecycle rules are set by
[HOMELAB-ADR-0001](./HOMELAB-ADR-0001-architecture-decision-records.md). New ADRs start from
[`TEMPLATE.md`](./TEMPLATE.md). Decisions the owner has made but that have no ADR yet are listed in
[`BACKLOG.md`](./BACKLOG.md).

## Index

| ID | Title | Status | Importance |
|---|---|---|---|
| [HOMELAB-ADR-0001](./HOMELAB-ADR-0001-architecture-decision-records.md) | Architecture decision records | accepted | structural |
| [HOMELAB-ADR-0002](./HOMELAB-ADR-0002-vision-scope-and-non-goals.md) | Vision, scope and non-goals | accepted | structural |
| [HOMELAB-ADR-0003](./HOMELAB-ADR-0003-project-model-identity-and-visibility.md) | Project model, naming, identity and visibility | accepted | structural |
| [HOMELAB-ADR-0004](./HOMELAB-ADR-0004-repository-layout.md) | Repository layout — layer, project | accepted | structural |
| [HOMELAB-ADR-0005](./HOMELAB-ADR-0005-languages-and-toolchains.md) | Languages, toolchains and cross-language interfaces | accepted | structural |
| [HOMELAB-ADR-0006](./HOMELAB-ADR-0006-bootstrap.md) | Bootstrap of the repository and offline recovery | accepted | structural |
| [HOMELAB-ADR-0007](./HOMELAB-ADR-0007-secrets-principles.md) | Secrets — principles | accepted | structural |
| [HOMELAB-ADR-0008](./HOMELAB-ADR-0008-definition-of-done.md) | Definition of Done for milestones | accepted | structural |
| [HOMELAB-ADR-0009](./HOMELAB-ADR-0009-third-party-source-dependencies.md) | Third-party source dependencies | accepted | structural |
| [HOMELAB-ADR-0010](./HOMELAB-ADR-0010-imports-and-artifact-dependencies.md) | Imports, declaration files and artifact dependencies | accepted | structural |
| [HOMELAB-ADR-0011](./HOMELAB-ADR-0011-three-systems-and-the-seed.md) | One system builds, one tests, one provides; the bootstrap is a seed | proposed | structural |
| [CONTENT-ADDRESSED-STORE-ADR-0001](./CONTENT-ADDRESSED-STORE-ADR-0001-object-model.md) | Object model, identity and canonical encoding | accepted | architectural |
| [CONTENT-ADDRESSED-STORE-ADR-0002](./CONTENT-ADDRESSED-STORE-ADR-0002-durability-and-integrity.md) | On-disk instance, durability and integrity | accepted | architectural |
| [CONTENT-ADDRESSED-STORE-ADR-0003](./CONTENT-ADDRESSED-STORE-ADR-0003-c-abi.md) | C ABI for non-Rust consumers | accepted | architectural |
| [CONTENT-ADDRESSED-STORE-ADR-0004](./CONTENT-ADDRESSED-STORE-ADR-0004-ocaml-binding-in-the-store-project.md) | The store's project holds its OCaml binding | accepted | local |
| [SEXP-LANG-ADR-0001](./SEXP-LANG-ADR-0001-syntax-semantics-and-evaluation.md) | Common language: syntax, semantics and evaluation | accepted | architectural |
| [SEXP-LANG-ADR-0002](./SEXP-LANG-ADR-0002-modules-libraries-and-host-interface.md) | Common language: modules, standard library and host interface | accepted | architectural |
| [BUILD-ADR-0001](./BUILD-ADR-0001-build-language-and-evaluation.md) | Build files in the common language | accepted | architectural |
| [BUILD-ADR-0002](./BUILD-ADR-0002-planning-and-result-reuse.md) | Plan actions and validate result reuse | accepted | architectural |
| [BUILD-ADR-0003](./BUILD-ADR-0003-action-execution.md) | Execute actions inside the build engine | accepted | architectural |
| [PACKAGE-ADR-0001](./PACKAGE-ADR-0001-packages-candidates-and-installation.md) | Packages, candidates and installation | accepted | architectural |
| [TEST-ADR-0001](./TEST-ADR-0001-test-runs-classes-and-reuse.md) | Test runs — contract, result classes and reuse (revised 2026-12-29 for the request, its configuration and reuse, pending the owner's review) | accepted | architectural |
| [TEST-ADR-0002](./TEST-ADR-0002-scenarios-declarations-planning-and-runner.md) | Scenarios — declarations, planning and the runner (revised 2026-12-29 for `:asked`, the build configuration and the revision, pending the owner's review) | accepted | architectural |

## Register of minor decisions

Decisions too small for an ADR. Each entry records its date, owner and source.

| Date | Owner | Decision | Source |
|---|---|---|---|
| 2026-12-09 | HOMELAB | Repository documents are written in English; discussions with the owner are in French. | Owner, 2026-12-09 |
| 2026-12-09 | HOMELAB | Commit and tag signing are disabled in the repository's local Git configuration, because the in-house version control will import the history. | Owner, 2026-12-09 |
| 2026-12-09 | HOMELAB | The build product `build` owns the build language, its files and their validation; its ADRs carry the `BUILD` prefix. | Owner, 2026-12-09; prefix renamed by the owner, 2026-12-14 |
| 2026-12-09 | HOMELAB | Until the homelab has its own backups, the `main` and `adr` branches are pushed to GitHub as an extra off-site copy. | Owner, 2026-12-09 |
| 2026-12-09 | HOMELAB | Documentation lives on the orphan branch `docs`, checked out as the `docs/` worktree at the root of `main`, the same way as `adr`. | Owner, 2026-12-09 |
| 2026-12-09 | HOMELAB | There is no graph library project for now. Graph logic stays inside its consumers: reference traversal in the content-addressed store, the target and action graphs in the build engine. | Owner, 2026-12-09 |
| 2026-12-09 | HOMELAB | Milestone entries and their evidence live on the orphan branch `milestones`, checked out as the `milestones/` worktree at the root of `main`, until the forge exists. Only the owner opens and closes a milestone. | Owner, 2026-12-09 |
| 2026-12-09 | HOMELAB | The seed lives in `bootstrap/` at the root of `main`. A pin is plain files of the repository: for each archive, the URLs to try in order and a SHA-256 checksum. The package system owns the pins; the seed reads those that seeding needs. | Owner, 2026-12-09 |
| 2026-12-09 | HOMELAB | Where a toolchain publishes signatures, the signature is verified when a pin is created or changed, with the verification tool (`minisign`, `gpg`) given explicitly to the package system's update. The seed verifies only the pinned checksum. | Owner, 2026-12-09 |
| 2026-12-14 | HOMELAB | The repository and the ecosystem are named `homelab`. The owner's machines that serve it are called the home servers. | Owner, 2026-12-14 |
| 2026-12-14 | HOMELAB | `BUILD-ENGINE-ADR-0001`, `BUILD-ENGINE-ADR-0002` and `BUILD-ENGINE-ADR-0003` were renamed to [BUILD-ADR-0001](./BUILD-ADR-0001-build-language-and-evaluation.md), [BUILD-ADR-0002](./BUILD-ADR-0002-planning-and-result-reuse.md) and [BUILD-ADR-0003](./BUILD-ADR-0003-action-execution.md), respectively. The rename kept the numbers; these links resolve the old identifiers cited in earlier milestones and commits. | Owner, 2026-12-14 |
| 2026-12-14 | BUILD | The `build` product has five sibling projects in `system/`: `build-engine` (library providing rule and artifact contracts, graph, planning, cache, execution and validation), `build-cli` (assembles components and the user interface and produces the installed `hlab-build` binary), `build-lang` (pure build-language reader and evaluator with quotas and diagnostics, testable without a store or Rust compiler), and the OCaml libraries `build-rules-rust` and `build-rules-ocaml` (translate Rust and OCaml declarations, respectively, into artifacts and actions). Backends depend on a contract; the cache and executor do not depend on concrete backends; the CLI assembles implementations explicitly, with no dynamic plugins or anticipatory `build-common` project. | Owner, 2026-12-14 |
| 2026-12-14 | BUILD | Build files are named `build.sexp` and discovered by exact name; their first form names the dialect and its version. | Owner, 2026-12-14 |
| 2026-12-14 | BUILD | A change to the build-file format, its name included, needs no compatibility path: the build engine reads only the current name and version, and earlier revisions are not interpreted. See [BUILD-ADR-0001](./BUILD-ADR-0001-build-language-and-evaluation.md). | Owner, 2026-12-14 |
| 2026-12-14 | HOMELAB | Third-party pins have the format of every pin: an ordered list of archive URLs and a SHA-256 manifest. Fetching them needs the network; offline rebuilding is left to the recovery exercise (HOMELAB-ADR-0006). | Owner, 2026-12-14 |
| 2026-12-14 | BUILD | **Temporary.** Until the test command runs the tests native to a language ([TEST-ADR-0001](./TEST-ADR-0001-test-runs-classes-and-reuse.md)), the build engine runs each as a second cacheable action after its compilation, with declared inputs and the runtime's identity. A failing run never invalidates the compilation. | Owner, 2026-12-14; temporary by his word of 2026-12-29 |
| 2026-12-14 | BUILD | Toolchains are declared in `toolchains.sexp` at the repository root, not by the bootstrap, until the package manager declares them. Pins are shared by reference (identity rule replaced on 2026-12-15). The local configuration only locates toolchain roots. The Linux base shell and utilities are trusted platform inputs outside toolchain identity. | Owner, 2026-12-14 |
| 2026-12-15 | HOMELAB | Third-party pins and their build files live under `third-party/` at the repository root, shared by every consumer. A dedicated fetch step verifies and unpacks pinned archives into a cache outside the checkout; build files declare files relative to that external root, which the build engine measures like a toolchain root and never fetches itself. | Owner, 2026-12-15 |
| 2026-12-15 | BUILD | A toolchain's identity is the hash vouched for by its installer (the SHA-256 of its pins) plus the measured bytes of its glue: launchers, link drivers and environment scripts. The build engine does not reread installed trees; their integrity belongs to the installer. See [BUILD-ADR-0002](./BUILD-ADR-0002-planning-and-result-reuse.md). Zig caches are private to each action. | Owner, 2026-12-15 |
| 2026-12-15 | HOMELAB | `toolchains.sexp` and `third-party/` are interim. The package manager will declare and pin toolchains and third-party sources under `packages/`; the build engine's contract only requires a declared root and an installer hash, whoever installed it. | Owner, 2026-12-15 |
| 2026-12-15 | BUILD | The `build` product gains a sixth project, `build-rules-c`: rules for C that is not OCaml glue, such as the tests of a C ABI, built with a `c` toolchain (`zig cc` and the pinned C runtime). C stubs of an OCaml library are declared by that library's target and compiled with the OCaml toolchain. | Owner, 2026-12-15 |
| 2026-12-15 | BUILD | OCaml targets select their sources with paths or globs, like Rust targets. The module names of a toolchain's standard library are declared once with that toolchain, not in each target. | Owner, 2026-12-15 |
| 2026-12-15 | HOMELAB | Until the build engine has an external source root, no third-party source enters the build: the upstream BLAKE3 crate and its dependencies, `rustix`, `proptest`, `qcheck-core`, `cmdliner`, Menhir and Zarith are deferred. Outcomes and reasons are recorded in `third-party/README.md` on `main`. | Owner, 2026-12-15 |
| 2026-12-15 | BUILD | A rule determines the toolchain it uses, and the target platform comes from that toolchain's declaration: build files name neither. Platforms and variants get their own study. | Owner, 2026-12-15 |
| 2026-12-21 | HOMELAB | While the project is at its foundations, accepted ADRs may be revised in place instead of superseded, as an exception to the immutability rule of [HOMELAB-ADR-0001](./HOMELAB-ADR-0001-architecture-decision-records.md). Each revision stays flagged in the index until the owner reviews it. | Owner, 2026-12-21 |
| 2026-12-21 | BUILD | Build files start with `(ns build {…} (:require …))` and carry no version, which replaces the 2026-12-14 entry on a first form naming the dialect and its version. The reader and evaluator move from `build-lang` to `foundation/sexp-lang`; `build-lang` keeps the build vocabulary. See [BUILD-ADR-0001](./BUILD-ADR-0001-build-language-and-evaluation.md). | Owner, 2026-12-21 |
| 2026-12-22 | HOMELAB | A namespace of the common language starts with its product's name, and its file lives under `modules/` in one project of that product (`PRODUCT.a.b` is `modules/a/b.sexp`); tests written in the language live under `tests/modules/`. This replaces the project-name prefix and the project-directory root. See [HOMELAB-ADR-0003](./HOMELAB-ADR-0003-project-model-identity-and-visibility.md). | Owner, 2026-12-22 |
| 2026-12-22 | BUILD | The build vocabulary lives with what it describes: `build.core` in `build-engine`, and each rules project holds the namespace of its rules (`build.rust`, `build.ocaml`, `build.c`). `build-lang` disappears once the version 3 interpreter is deleted, which replaces its role in the 2026-12-14 and 2026-12-21 entries. See [BUILD-ADR-0001](./BUILD-ADR-0001-build-language-and-evaluation.md). | Owner, 2026-12-22 |
| 2026-12-22 | BUILD | The build engine's configuration names where namespaces are read from when a workspace does not hold them: one required line names the project of the language library, by a path relative to each workspace or an absolute one, and repeatable lines name external projects that only provide namespaces, none of whose targets enters the graph. Test workspaces use them to read `sexp-lang.*` and `build.*` from the repository. See [BUILD-ADR-0001](./BUILD-ADR-0001-build-language-and-evaluation.md) and [SEXP-LANG-ADR-0002](./SEXP-LANG-ADR-0002-modules-libraries-and-host-interface.md). | Owner, 2026-12-22 |
| 2026-12-29 | HOMELAB | **Temporary.** Until toolchains are packages, the scripts of `bootstrap/` fetch, verify and update them from the pins of `bootstrap/pins/`, once on a host, and a build configuration names their root explicitly. These scripts and pins pass to the package system; the seed then keeps a fetch of the archives that seeding needs, and nothing else. | Owner, 2026-12-29 |
| 2026-12-29 | HOMELAB | **Temporary.** Until `hlab-test`, run on the workspace, runs again only what changed, a landing on `main` is judged by the script `bootstrap/gate.sh`, called the gate, which builds from nothing and starts the native tests, the suites of the test product and the scenarios. It goes when the test command does this by itself; nothing then stands beside `hlab-test` and the review of a milestone ([HOMELAB-ADR-0011](./HOMELAB-ADR-0011-three-systems-and-the-seed.md), [HOMELAB-ADR-0008](./HOMELAB-ADR-0008-definition-of-done.md)). | Owner, 2026-12-29 |
