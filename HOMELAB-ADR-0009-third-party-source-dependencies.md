---
id: HOMELAB-ADR-0009
title: Third-party source dependencies
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-14
accepted: 2026-12-14
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0006, BUILD-ADR-0001, BUILD-ADR-0002, BUILD-ADR-0003, HOMELAB-ADR-0011]
---

# HOMELAB-ADR-0009 — Third-party source dependencies

## Context

- Reuse software when rewriting it teaches nothing; never invent cryptographic primitives
  (HOMELAB-ADR-0002). A build must use verified, pinned sources without resolving or updating
  dependencies against a registry (HOMELAB-ADR-0005).
- One planner must see the whole dependency graph (BUILD-ADR-0001 through BUILD-ADR-0003).
  The seed must still build the store and engine from pinned archives without a build engine
  or a package manager, and recovery must be possible offline (HOMELAB-ADR-0006).
- This policy covers source inputs to projects, not the package recipes in `packages/` selected
  by system compositions (HOMELAB-ADR-0004).

## Decision

- `build.sexp` and committed, per-dependency pin records are authoritative. Native manifests and
  lockfiles (`Cargo.toml`, `Cargo.lock`, opam and Dune files, `package.json`, and equivalents)
  are never planning inputs. If generated for tooling, they are generated outside the VCS.
- Each pin records the canonical source archive URL, exact version or revision, archive SHA-256
  and, when published, the registry checksum (an explicit reference suffices if identical).
  It records how verification was performed and the evidence source, including the signer if used.
  At pin creation or update, check the registry checksum and archive signature where published;
  require at least one of the two. A locally computed digest alone does not verify origin.
- Each pin records the applicable licences, selected features and configuration, and references
  to the selected dependency pins. Those pins record their own edges, closing the transitive graph.
  A pin points to ordinary `build.sexp` targets for its recipe: the build engine plans direct
  `rustc` or `ocamlopt` invocations through its rules for Rust or OCaml, respectively.
- Record any required probe result as an explicit value for the relevant platform and toolchain,
  including the Rust `--cfg` and feature values. Never run `build.rs`, use the `cc` crate or run
  `autocfg`-style probes at build time. Cargo, opam and Dune neither plan nor run the build.
- The package system owns the pins and fetches (HOMELAB-ADR-0011): only declared pinned archives,
  into an explicitly configured cache outside the checkout keyed by archive SHA-256. Verify the SHA-256 on fetch and before use from the cache; reject a
  mismatch before extraction. Targets consume verified, unpacked sources as declared inputs.
  Only declared archive fetches may use the network; no build queries a registry to resolve pins.
- A separate, explicit pin update, of the package system, verifies the new archives and reviews
  the resulting closure and recipes before committing changes. Building never changes a pin or selects an upgrade.
- The seed builds everything linked into `hlab-build`, including through the store, from the
  same pins and archives, which it fetches by itself, without invoking the build engine.
- Each consuming project's ADR closes its third-party list (HOMELAB-ADR-0005). Test-only
  dependencies follow the same rules and are never linked into installed artifacts.
- The owner reviews the recorded licence terms for the chosen use and linking mode, and checks
  notice, source and other obligations before conveying sources or binaries. Conveying a binary
  statically linked under the LGPL's combined-work terms requires providing for relinking
  ([LGPL 2.1 §6](https://www.gnu.org/licenses/old-licenses/lgpl-2.1.en.html),
  [LGPL 3 §4(d)](https://www.gnu.org/licenses/lgpl-3.0.en.html)).

## Rejected alternatives

- Cargo or opam lockfiles as authority: native tools record resolutions but would own part of the graph.
- Let Cargo or Dune build third-party code: convenient upstream recipes would hide actions and edges.
- Resolve at build time: even constrained resolution can change the graph without a reviewed pin update.
- Vendor every source archive: a checkout is self-contained, but upstream releases inflate its history.
- Git submodules: revision pins still require extra checkouts and do not verify the published archive.
- Separate monorepo of mirrors: it preserves copies but adds a repository to maintain and recover.

## Consequences

- Maintain recipes and explicit configuration. Prefer dependencies without probes to keep the seed small.
- With no local copy, an unreachable origin blocks rebuilding. Recovery kits carry the pins' archives.

## Verification

- Review pin evidence, licence terms, explicit configuration and graph closure against project ADRs.
- Trace a cold fetch; corrupt a cached archive and check refusal. With verified archives present,
  rebuild with networking disabled and conflicting native manifests; the build graph and pins must not change.
- When the seed changes, check that it reads the same pins as the build. Inspect installed
  targets' link graphs for test-only dependencies.
