# Sekkeizu architecture decisions

This orphan branch, `adr`, holds Sekkeizu's architecture decision records until the dedicated ADR
service exists. Naming, ownership and lifecycle rules are set by
[SEKKEIZU-ADR-0001](./SEKKEIZU-ADR-0001-architecture-decision-records.md). New ADRs start from
[`TEMPLATE.md`](./TEMPLATE.md). Decisions the owner has made but that have no ADR yet are listed in
[`BACKLOG.md`](./BACKLOG.md).

## Index

| ID | Title | Status | Importance |
|---|---|---|---|
| [SEKKEIZU-ADR-0001](./SEKKEIZU-ADR-0001-architecture-decision-records.md) | Architecture decision records | accepted | structural |
| [SEKKEIZU-ADR-0002](./SEKKEIZU-ADR-0002-vision-scope-and-non-goals.md) | Vision, scope and non-goals | accepted | structural |
| [SEKKEIZU-ADR-0003](./SEKKEIZU-ADR-0003-project-model-identity-and-visibility.md) | Project model, naming, identity and visibility | accepted | structural |
| [SEKKEIZU-ADR-0004](./SEKKEIZU-ADR-0004-repository-layout.md) | Repository layout — layer, domain, project | accepted | structural |
| [SEKKEIZU-ADR-0005](./SEKKEIZU-ADR-0005-languages-and-toolchains.md) | Languages, toolchains and cross-language interfaces | accepted | structural |
| [SEKKEIZU-ADR-0006](./SEKKEIZU-ADR-0006-bootstrap.md) | Bootstrap of the repository and offline recovery | accepted | structural |
| [SEKKEIZU-ADR-0007](./SEKKEIZU-ADR-0007-secrets-principles.md) | Secrets — principles | accepted | structural |
| [SEKKEIZU-ADR-0008](./SEKKEIZU-ADR-0008-definition-of-done.md) | Definition of Done for milestones | accepted | structural |
| [KURA-ADR-0001](./KURA-ADR-0001-object-model.md) | Object model, identity and canonical encoding | accepted | architectural |
| [KURA-ADR-0002](./KURA-ADR-0002-durability-and-integrity.md) | On-disk instance, durability and integrity | accepted | architectural |
| [KUMIKI-ADR-0001](./KUMIKI-ADR-0001-action-execution.md) | Execute resolved build actions | accepted | architectural |
| [KUMIKI-ADR-0002](./KUMIKI-ADR-0002-in-process-c-abi.md) | Call Kumiki in process through its C ABI | accepted | architectural |
| [DANDORI-ADR-0001](./DANDORI-ADR-0001-build-language-and-evaluation.md) | Build declarations and restricted evaluation | proposed | architectural |
| [DANDORI-ADR-0002](./DANDORI-ADR-0002-planning-and-result-reuse.md) | Plan actions and validate result reuse | proposed | architectural |

## Register of minor decisions

Decisions too small for an ADR. Each entry records its date, owner and source.

| Date | Owner | Decision | Source |
|---|---|---|---|
| 2026-12-09 | SEKKEIZU | Repository documents are written in English; discussions with the owner are in French. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Commit and tag signing are disabled in the repository's local Git configuration, because Kiseki will import the history. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Dandori owns the build language, its files and their validation: its ADRs carry the `DANDORI` prefix. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Until Sekkeizu has its own backups, the `main` and `adr` branches are pushed to GitHub as an extra off-site copy. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Documentation lives on the orphan branch `docs`, checked out as the `docs/` worktree at the root of `main`, the same way as `adr`. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Kizuna is not a project for now. Graph logic stays inside its consumers: the action graph in Kumiki, reference traversal in Kura, the target graph in Dandori. The name is reserved. For action planning, see the later [KUMIKI-ADR-0001](./KUMIKI-ADR-0001-action-execution.md), which assigns it to the caller. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Initial toolchain pin: Zig 0.17.1. Pins move to the toolchain configuration once it exists. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Milestone entries and their evidence live on the orphan branch `milestones`, checked out as the `milestones/` worktree at the root of `main`, until the forge exists. Only the owner opens and closes a milestone. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | The routine bootstrap lives in `bootstrap/` at the root of `main`. Toolchain pins are plain files that its scripts read: for each toolchain and platform, the URLs to try in order and a SHA-256 checksum. | Owner, 2026-12-09 |
| 2026-12-09 | SEKKEIZU | Where a toolchain publishes signatures, the signature is verified when a pin is created or changed, with a `minisign` given explicitly to the update procedure. The routine bootstrap verifies only the pinned checksum. | Owner, 2026-12-09 |
