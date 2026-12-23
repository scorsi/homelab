---
id: HOMELAB-ADR-0003
title: Project model, naming, identity and visibility
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0004, HOMELAB-ADR-0010, SEXP-LANG-ADR-0002]
---

# HOMELAB-ADR-0003 — Project model, naming, identity and visibility

## Context

The repository will hold up to hundreds of projects. The owner and the agents that work on it must
recognise a project's role from its name, without a lookup table. Paths change when the repository is
reorganised; references, history and old revisions must survive those moves. On a host, what the
homelab installs must be distinguishable from everything else. A dependency between projects is a
contract, and must never be widened or narrowed silently.

## Decision

- **Project**: one main implementation language and normally one main artifact. Several binaries are
  acceptable for tightly coupled roles. A library can be a project without being a daemon.
- **Product**: a family of sibling projects sharing a leading name (`forge-server`, `forge-ui`).
  Each member declares its product in its own build file; there is no central list. All members share
  one layer (HOMELAB-ADR-0004).
  - `hlab-build build <product>` builds every member, reusing compatible results.
  - Installation is a separate step that selects artifacts.
- **Install from a revision**: internal components carry no version of their own. A generation records
  the resolved revision and its exact artifacts. Rollback reuses that record.
- **Names** describe what a project provides (`content-addressed-store`, `build-engine`):
  - English, lower-case kebab-case, at most 64 characters;
  - related projects share a leading word, so they sort together;
  - unique in the repository, and never reused for another responsibility;
  - the project's README opens with a one-line description.
- **Installed names**: everything a project of the homelab installs on a host (executables, shared
  libraries, services, system users) starts with `hlab-`. Each project declares short names
  (`hlab-build`). Software from outside the repository keeps its own names.
  Test and development executables are never installed.
- **Identity**: a project is identified by its logical name, not its path.
  - A reference to another project names a target that project exports, as `PROJECT:TARGET`.
    Inside a project, targets are referenced directly.
  - A namespace of the common language starts with its product's name: `PRODUCT.a.b` is the file
    `modules/a/b.sexp` of exactly one project of that product, by convention, with nothing to
    declare. The same file in two projects of a product is refused.
  - Names resolve from an index built from the declarations in the snapshot. There is no registry
    service and no committed generated file.
- **Exports and visibility**: a target that other projects may consume is exported by its own
  project, under its own name, with an explicit visibility: `product` (members of the same product)
  or `public`. An export without a visibility is invalid.
  - A target that is not exported is private to its project.
  - A namespace that other projects may require states the same visibility in the attribute map of
    its `ns` form; without one, it is private to its project.
  - Visibility is checked on the dependencies actually resolved, features and transitively
    forwarded artifacts included.

## Rejected alternatives

- Proper names (Japanese or otherwise): a name says nothing about the role, and must be memorised.
- Proper names as identity with descriptive paths: every project has two names to keep in sync.
- Installed names without a prefix: they collide with host tools and cannot be told apart.
- `hl-` as prefix: `hl` already exists as a command.
- Path as identity: every move breaks references.
- A live registry: historical checkouts would need a running service.
- Default visibility: it changes a contract silently.
- A visibility on every target plus separate aliases: visibility only matters across projects, and
  a second name for the same target confuses its consumers.
- One project per product: the parts have different languages.

## Consequences

Names and ADR prefixes are long. Build files are more verbose. The build engine builds the name index
on every evaluation, including on historical snapshots.

## Open questions

- What happens to consumers when an exporting project is renamed.
- Platforms and variants.

## Verification

The build engine rejects an export without a visibility, a cross-project reference to a target that is
not exported or not visible to the consumer, an invalid name or a duplicate name. Tests cover
dependencies resolved through features. The package manager refuses to install an unprefixed name.
