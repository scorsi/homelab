---
id: PACKAGE-ADR-0001
title: Packages, candidates and installation
status: proposed
importance: architectural
owner: PACKAGE
created: 2026-12-23
accepted:
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0010, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002, CONTENT-ADDRESSED-STORE-ADR-0003, BUILD-ADR-0001, BUILD-ADR-0002, BUILD-ADR-0003]
---

# PACKAGE-ADR-0001 — Packages, candidates and installation

## Context

- What a host runs must be installable from a store alone, without the workspace, the bootstrap or
  the store that built it. Nothing is installed from an incomplete or unverified closure
  (CONTENT-ADDRESSED-STORE-ADR-0002).
- One planner sees the whole graph and every build is validated the same way (BUILD-ADR-0002,
  BUILD-ADR-0003). What an artifact needs at run time is known where it is produced; a second
  statement of it drifts.
- The store traverses references and never interprets payloads
  (CONTENT-ADDRESSED-STORE-ADR-0001). Installed names carry `hlab-` (HOMELAB-ADR-0003). A required
  choice is never implied.

## Decision

- **Product**: `package`, in `system/`, in OCaml as system tooling (HOMELAB-ADR-0005), with no
  third-party package. `package-manager` holds the package backend, the node formats, installation
  and the executable `hlab-package`; `package-lang` holds the `package.*` namespaces over the
  backend's rule functions (BUILD-ADR-0001). The backend implements the build engine's rule
  contract and uses its store binding: the engine exports its library to it.
- **Packages**: a package is a target declared with `deftarget` in the build file of the project
  that builds the software; `packages/` keeps software from outside the repository
  (HOMELAB-ADR-0004). It names itself and references the targets it contains, by value in its file
  and by label elsewhere, never a workspace path. It places their exports in its tree and names its
  commands, each an executable of that tree whose name starts with `hlab-`.
- **Profiles**: a profile is a target that selects packages, names its platform and states the
  capabilities that platform provides, each a name and an absolute path. An artifact that no
  toolchain of that platform produced is refused.
- **One resolution**: the engine resolves package and profile targets like any other (edges,
  exports, visibility, layers) and builds what is missing through its normal path. The backend
  receives resolved artifacts with their references; it resolves no label and reads no workspace.
- **Requirements**: a rule backend states, with each artifact it promises, what that artifact needs
  to run: outputs of its own target beside it, or a capability at an absolute path. Packages and
  profiles declare no requirement. Requirements belong to resolved artifact specifications and
  change no action key. Toolchains and test tools are never requirements.
- **Candidates**: `hlab-build` prepares a profile at an explicit source revision into a candidate,
  a manifest pinned to exact objects, which creates no generation. Every requirement of every
  packaged artifact is resolved first, by the package's own tree or by a capability the profile
  states; an unresolved one refuses the candidate, naming the requirement, the package and the
  artifact, and nothing is written. A plan whose outputs are not built is not a candidate.
- **Nodes**: packages and candidates are store nodes. A package node references its tree, then the
  packages it requires; its payload carries its name, platform, commands and requirements, each
  with the path of its artifact in the tree. A candidate node references its packages; its payload
  carries the profile, the platform, the stated capabilities, the source revision and the
  resolution of every requirement. Payloads are strict canonical encodings with a magic, a kind
  and a format version, laid out with known-answer vectors in the package manager's format
  document; none holds a reference, an id, a workspace path or a time.
- **Roots**: a package tree names no store location and no path of its own installation. The root
  of a candidate is the union of its package trees; a path that two packages provide is refused
  when the candidate is prepared and when it is installed.
- **Installation**: `hlab-package` reads a candidate from a store by its reference and evaluates
  nothing. Before it writes, it refuses a node that is corrupt, not canonical or of an unknown
  version, a command without the prefix, a requirement without a resolution and a closure that
  misses a tree or a node. The store's closure does not open blobs: installation materializes
  into a staging directory beside the destination, each blob verified as it is written, and
  publishes the root with one rename that replaces nothing. On any failure the root does not
  exist, and the diagnostic names the object and the path that needs it. The root holds the
  trees and nothing else; installing activates nothing.

## Rejected alternatives

- Requirements declared by packages: a second source beside the backend that knows the artifact.
- Requirements in action keys: a change to what an artifact needs would rebuild identical bytes.
- Packages that list workspace paths: files would reach a host without passing through the graph.
- The package manager resolving labels itself: a second resolver, and visibility checked twice.
- References or ids in payloads: the store's closure would miss them.
- A candidate that references one composed root tree: every package tree would be stated twice.
- One directory per package at a stable store path: every artifact would embed where it lives.
- Checking every blob before materializing: each is read twice; staging verifies while it writes.
- `hlab-package` registering the engine's backends: two lists to keep equal, for a command that
  only reads nodes.
- The vocabulary under `modules/` of `package-manager`: recipes and profiles would require a
  namespace of the project that installs them.
- A version solver: one snapshot fixes one revision of everything it builds.

## Consequences

- `hlab-build` links the package backend, so the bootstrap seed compiles it.
- A capability is a statement of the profile: nothing checks that a host really provides it.
- An installed root is one directory: replacing it atomically belongs to generations.

## Open questions

- Capabilities provided by packages, requirements on other packages, and software that needs a
  stable installed path: with the first third-party recipes.
- Where host profiles and the base system are declared, and how a platform chooses among several
  toolchains: with the first image.
- Roots, pins and collection of candidate closures, and the durability of an installed root across
  a power loss: with generations.

## Verification

- A profile without a capability that an artifact requires is refused, naming requirement, package
  and artifact; removing the requirement from the backend needs no declaration edit.
- The closure of a candidate is exactly its nodes, trees and files; importing the installed root
  into a fresh store yields the tree's reference; the installed command runs with the workspace,
  the bootstrap and the building store hidden.
- A missing blob, tree or node fails installation before the root exists, naming object and path.
- An unprefixed command, an unexported target, a corrupt node and an unknown format version are
  refused before any installation.
- Encodings match known-answer vectors from an independent encoder; every payload the decoder
  accepts re-encodes to the same bytes.
- Preparing twice with unchanged inputs executes no action and yields the same reference; a
  vocabulary edit that leaves declarations equal changes no candidate.
