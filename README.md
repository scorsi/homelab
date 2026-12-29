# Homelab milestones

This orphan branch, `milestones`, holds the homelab's milestone entries until the forge exists. An entry
specifies a milestone, its acceptance criteria and invariants, and records the evidence required by the
Definition of Done (HOMELAB-ADR-0008). Entries apply decisions; they never make them. Decisions live on
the `adr` branch.

- **Name**: `M<NNNN>-<slug>.md`. Numbers follow the order of the path, across all products. A number
  is never reused: an entry that is inserted later takes the next free number, the index lists the
  entries in the order of the path, and the entry says what it follows.
- **Products**: the `products` field lists every product the milestone delivers or changes.
- **Status**: `proposed` → `opened` → `closed`, or `abandoned`. Agents write `proposed` entries. Only the
  owner sets `opened`, `closed` or `abandoned`, and fills the matching date.
- New entries start from [`TEMPLATE.md`](./TEMPLATE.md).

## Index

| ID | Title | Products | Status |
|---|---|---|---|
| [M0001](./M0001-toolchain-bootstrap.md) | Toolchain bootstrap | — | closed |
| [M0002](./M0002-content-addressed-store.md) | Content-addressed store | CONTENT-ADDRESSED-STORE | closed |
| [M0003](./M0003-build-engine-builds-and-tests-the-store.md) | The build engine builds and tests the content-addressed store | BUILD-ENGINE, CONTENT-ADDRESSED-STORE | closed |
| [M0004](./M0004-common-language-and-standard-library.md) | The common language and its standard library | SEXP-LANG | closed |
| [M0005](./M0005-native-build-integration-and-migration.md) | Native build integration and migration to the common language | BUILD, SEXP-LANG | closed |
| [M0006](./M0006-first-package-installed-from-the-store.md) | The package manager installs hlab-build from the store | BUILD, CONTENT-ADDRESSED-STORE, PACKAGE | closed |
| [M0007](./M0007-scenario-tests-in-the-common-language.md) | Scenario tests in the common language | BUILD, TEST, SEXP-LANG, CONTENT-ADDRESSED-STORE, PACKAGE | closed |
| [M0017](./M0017-test-command-runs-only-what-changed.md) | The test command, run on the workspace, runs again only what changed | TEST, BUILD, PACKAGE | closed |
| [M0018](./M0018-native-tests-run-by-the-test-command.md) | The test command runs every test, the native ones and those of the test product itself | TEST, BUILD | proposed |
| [M0019](./M0019-tests-cost-less-to-keep-and-run.md) | The tests cost less to keep and to run again | TEST, BUILD, PACKAGE, CONTENT-ADDRESSED-STORE, SEXP-LANG | proposed |
| [M0008](./M0008-build-rules-in-the-common-language.md) | Build rules written in the common language, starting with Zig | BUILD | proposed |
| [M0009](./M0009-shell-free-distributions-and-rootfs-tests.md) | Shell-free relocatable distributions and isolated rootfs tests | BUILD, PACKAGE, TEST | proposed |
| [M0010](./M0010-third-party-recipes.md) | Third-party recipes under packages/ | BUILD, PACKAGE | proposed |
| [M0011](./M0011-toolchains-declared-by-recipes.md) | Toolchains as packages; pins, fetch and update pass to the package system | BUILD, PACKAGE | proposed |
| [M0012](./M0012-direct-boot-vm-tests.md) | Scenario tests in direct-boot virtual machines | IMAGE, MACHINE, TEST | proposed |
| [M0013](./M0013-offline-installation.md) | Offline installation from removable media | IMAGE, MACHINE, PACKAGE, GENERATION | proposed |
| [M0014](./M0014-generations-update-and-rollback.md) | Generations survive an interrupted update and roll back offline | GENERATION, CONTENT-ADDRESSED-STORE, IMAGE, MACHINE | proposed |
| [M0015](./M0015-first-service-without-orchestrator.md) | A first service packaged, tested and deployed without the orchestrator | PACKAGE, TEST, GENERATION | proposed |
| [M0016](./M0016-own-vmm-boots-the-test-image.md) | The own virtual machine monitor boots the test image | MACHINE, TEST | proposed |
