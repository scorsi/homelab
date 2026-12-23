---
id: PACKAGE-ADR-0001
title: Packages, candidates and installation
status: accepted
importance: architectural
owner: PACKAGE
created: 2026-12-23
accepted: 2026-12-23
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0010, SEXP-LANG-ADR-0002, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002, CONTENT-ADDRESSED-STORE-ADR-0003, BUILD-ADR-0001, BUILD-ADR-0002, BUILD-ADR-0003]
---

# PACKAGE-ADR-0001 — Packages, candidates and installation

## Context

- What a host runs must be installable from a store alone, without the workspace, the bootstrap or
  the store that built it. Nothing is installed from an incomplete or unverified closure
  (CONTENT-ADDRESSED-STORE-ADR-0002).
- Building and packaging are two concerns: a build file says how artifacts are made, and
  `deftarget` belongs to it (BUILD-ADR-0001); what is installed together is declared apart.
- One planner sees the whole graph and every build is validated the same way (BUILD-ADR-0002,
  BUILD-ADR-0003). What an artifact needs at run time is known where it is produced; a second
  statement of it drifts.
- The store traverses references and never interprets payloads
  (CONTENT-ADDRESSED-STORE-ADR-0001). What the homelab builds installs names that carry `hlab-`
  (HOMELAB-ADR-0003). A required choice is never implied.

## Decision

- **Product**: `package`, two projects in `system/`, in OCaml as system tooling (HOMELAB-ADR-0005),
  with no third-party package. `package-manager` is a library: the package host, the `package.*`
  namespaces under its `modules/` (HOMELAB-ADR-0003), the node formats, the preparation of
  candidates and installation. `package-cli` assembles it into the executable `hlab-package`. No
  project exists for the vocabulary alone.
- **Package files**: only a project that builds something to install holds a package file: one
  `package.sexp`, beside its build file and discovered by that exact name. Its first form is
  `(ns package (:require …))`, and that namespace can never be required. The package manager is
  the host that evaluates it (SEXP-LANG-ADR-0002), without capability and under explicit limits; a
  package file belongs to the build system (HOMELAB-ADR-0010). The project is named once, by its
  build file.
- **Declarations**: `defpackage` binds a value of the package vocabulary to a definition that the
  host collects; nothing else declares. A package is not a target: it never enters the build
  graph, and `hlab-build` never reads a package file. An export states a visibility, as for
  targets (HOMELAB-ADR-0003).
- **Packages**: a package says what is installed; where its files come from is exactly one of two
  origins. A built package references build targets of the homelab by label, never a workspace
  path, and is declared in the project that builds them; its commands start with `hlab-`. A
  fetched package names remote software, fetched and pinned, never built here; it is declared
  under `packages/` (HOMELAB-ADR-0004) and keeps its own command names. A package places its
  files in its tree, names its commands, each an executable of that tree, and names the packages
  it requires, by value in its file and by label elsewhere.
- **What a candidate is for**: the package manager declares no profile, host or image. Whoever
  asks for a candidate names the packages and the platform; neither is implied. What composes a
  host or an image owns those statements. An artifact that no toolchain of the platform produced
  is refused.
- **One resolution**: `hlab-package` contains no build engine and no rule backend. It runs
  `hlab-build`, named explicitly, as a process: the engine resolves the referenced labels as
  dependencies of the package file's project (exports, visibility, layers), builds what is
  missing through its normal path and reports each resolved artifact with its reference and its
  requirements. The package manager resolves no label and reads no source. The `hlab-package`
  package requires the `hlab-build` package.
- **Requirements**: a rule backend states, with each artifact it promises, what that artifact needs
  to run: outputs of its own target beside it, or a capability at an absolute path. A package
  restates none: what an artifact needs from outside its tree is provided by a package that its
  package requires. Requirements belong to resolved artifact specifications and change no action
  key. Test tools are never requirements.
- **Candidates**: `hlab-package` prepares the named packages and those they require, at an
  explicit source revision, into a candidate: a manifest pinned to exact objects, which creates no
  generation. An output that an artifact needs beside it and that the package's tree does not place
  there refuses the candidate, naming the requirement, the package and the artifact, and nothing
  is written. Nothing stands in for a package that is not declared yet. A plan whose
  outputs are not built is not a candidate.
- **Nodes**: packages and candidates are store nodes. A package node references its tree, then the
  packages it requires; its payload carries its name, platform, commands and requirements, each
  with the path of its artifact in the tree. A candidate node references its packages; its payload
  carries the named packages, the platform and the source revision. Payloads are strict canonical
  encodings with a magic, a kind and a format version, laid out with
  known-answer vectors in the package manager's format document; none holds a reference, an id, a
  workspace path or a time.
- **Roots**: a package tree names no store location and no path of its own installation. The root
  of a candidate is the union of its package trees; a path that two packages provide is refused
  when the candidate is prepared and when it is installed.
- **Installation**: `hlab-package` reads a candidate from a store by its reference; installing
  evaluates nothing and builds nothing. Before it writes, it refuses a node that is corrupt, not
  canonical or of an unknown version, a command of a built package without the prefix, an
  output missing beside the artifact that needs it and a closure that misses a tree or a node.
  The store's closure does not open blobs:
  installation materializes into a staging directory beside the destination, each blob verified
  as it is written, and publishes the root with one rename that replaces nothing. On any failure
  up to that rename the root does not exist, and the diagnostic names the object and the path that
  needs it. Reporting the result comes after: when only that fails, the command fails and the
  complete root stays. The root holds the trees and nothing else; installing activates nothing.

## Rejected alternatives

- Packages as targets declared with `deftarget` in build files: packaging would enter the build
  graph, and every engine would have to know the package rules to read a build file.
- A separate project for the package vocabulary: a namespace lives with what it describes.
- The engine evaluating package files: `hlab-build` and the bootstrap seed would carry packaging.
- The package manager linking the build engine: one executable would contain another product, and
  installing would carry every rule backend.
- Profiles declared in the package vocabulary: what a host receives is not a property of a
  package, and a profile over several projects has no project to live in.
- Capabilities stated when a candidate is asked: code that the first package of a shell replaces.
- Requirements declared by packages: a second source beside the backend that knows the artifact.
- Requirements in action keys: a change to what an artifact needs would rebuild identical bytes.
- Packages that list workspace paths: files would reach a host without passing through the graph.
- The package manager resolving labels itself: a second resolver, and visibility checked twice.
- References or ids in payloads: the store's closure would miss them.
- A candidate that references one composed root tree: every package tree would be stated twice.
- One directory per package at a stable store path: every artifact would embed where it lives.
- Checking every blob before materializing: each is read twice; staging verifies while it writes.
- A version solver: one snapshot fixes one revision of everything it builds.

## Consequences

- `hlab-build` gains a report of resolved artifacts and the check of labels asked on behalf of a
  project; it reads no package file, and the bootstrap seed does not change.
- Installing needs `hlab-package` alone; preparing a candidate needs `hlab-build` beside it.
- Packages are not seen by `affected` or by graph summaries: a candidate is compared by its
  reference.
- Until every package that software needs is declared, a candidate is not shown to be complete:
  the package node still records what each artifact needs.
- An installed root is one directory: replacing it atomically belongs to generations.

## Open questions

- How a fetched package is fetched, pinned and laid out, and toolchains as packages that
  `hlab-build` requires: with the first third-party recipes.
- How a package states what it provides to the artifacts of another, and software that needs a
  stable installed path: with the first third-party recipes.
- Which product declares what a host or an image receives, and how a platform chooses among
  several toolchains: with the first image.
- Roots, pins and collection of candidate closures, and the durability of an installed root across
  a power loss: with generations.

## Verification

- A package whose tree separates an artifact from an output it needs beside it is refused, naming
  requirement, package and artifact; removing a requirement from the backend needs no declaration
  edit.
- The closure of a candidate is exactly its nodes, trees and files; importing the installed root
  into a fresh store yields the tree's reference; the installed command runs with the workspace,
  the bootstrap and the building store hidden.
- A missing blob, tree or node fails installation before the root exists, naming object and path.
- An unprefixed command of a built package, an unexported target, a corrupt node and an unknown
  format version are refused before any installation.
- Encodings match known-answer vectors from an independent encoder; every payload the decoder
  accepts re-encodes to the same bytes.
- Preparing twice with unchanged inputs executes no action and yields the same reference; a
  vocabulary edit that leaves declarations equal changes no candidate.
- `hlab-build` evaluates and builds a workspace identically with and without its package files.
