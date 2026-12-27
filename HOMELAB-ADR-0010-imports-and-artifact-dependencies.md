---
id: HOMELAB-ADR-0010
title: Imports, declaration files and artifact dependencies
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-19
accepted: 2026-12-22
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, SEXP-LANG-ADR-0002, BUILD-ADR-0001]
---

# HOMELAB-ADR-0010 — Imports, declaration files and artifact dependencies

## Context

- A project depends only on its own or lower layers, for code and at run time; being built by a
  tool is not a dependency on it, and nothing above `system/` may be needed to rebuild
  `foundation/` and `system/` (HOMELAB-ADR-0004).
- Declaration files import namespaces of the common language. A foundation project's build file
  uses build vocabulary from `system/`, as it already uses rules implemented there.
- Namespaces requiring namespaces and targets consuming artifacts are two different relations;
  confusing them either forbids that use or empties the dependency rule.

## Decision

- **Two graphs**: the import graph links namespaces that require one another; the artifact graph
  links targets that consume the artifacts of others. Each is acyclic and checked by its owner: the
  language refuses import cycles, the build engine refuses artifact cycles. An import never creates
  an artifact edge, and an artifact edge never needs an import.
- **Declaration files belong to the build system**: a build file, a recipe or a composition, and
  every namespace loaded while evaluating it, is an input of the build system and part of `system/`
  wherever it lies. It may require namespaces of `foundation/`, of `system/`, and of its own
  project's layer or lower.
- **Artifact dependencies**: what a declaration file computes reaches the artifact graph only as
  declarations, whose edges follow the dependency rule of HOMELAB-ADR-0004. An import carries no
  artifact.
- **Test files belong to the test system**: a test file, a scenario, and every namespace loaded
  while evaluating or running one, is an input of the test system and part of `system/` wherever
  it lies, with the same allowance. What a scenario names, its runner and the contents of its
  environments, has that allowance too, and is no artifact dependency of its project. Being
  tested by a tool is no more a dependency on it than being built by it.
- **Running code**: any other program that loads namespaces while it runs follows the dependency
  rule of its project; those namespaces are run-time dependencies.
- **Visibility** applies to namespaces as to targets (HOMELAB-ADR-0003).

## Rejected alternatives

- One rule for imports and artifact edges: foundation build files could not use build vocabulary.
- Exempting declaration files from all checks: an infrastructure namespace could become needed to rebuild `system/`.
- Treating imports as artifact edges: library code would become an input of every action.
- One merged graph: a cycle in one relation would be hidden by, or blamed on, the other.

## Consequences

- A namespace loaded both while evaluating a declaration and while running a test is checked
  under both rules. Nothing loaded or checked for one context, and no capability, is reused by the
  other.

## Verification

- An import cycle is refused by the language; an artifact cycle by the build engine.
- A foundation build file that requires a `system/` namespace is accepted; one that requires an
  `infrastructure/` namespace is refused.
- A scenario of a `foundation/` project that loads a `system/` namespace is accepted; one that
  loads an `infrastructure/` namespace is refused.
- A namespace's bytes never appear among an action's inputs unless a run loads it.
