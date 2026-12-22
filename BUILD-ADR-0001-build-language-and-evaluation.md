---
id: BUILD-ADR-0001
title: Build files in the common language
status: accepted
importance: architectural
owner: BUILD
created: 2026-12-11
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0002, BUILD-ADR-0003]
---

# BUILD-ADR-0001 — Build files in the common language

## Context

- The engine resolves declarations against several workspaces to explain what changed. A build
  file must not inspect the host or run what it describes; thousands of files must evaluate in a
  fraction of a build.
- Projects repeat rule fields. A required choice is never implied: a shared value or policy is
  referenced explicitly, never copied and never applied as a default.
- The common language has modules, libraries and macros, no registration effect, and knows nothing
  of the build (SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002).
- A pattern that selects inputs differs from the files that currently match it.

## Decision

- **Files**: each project has one build file, `build.sexp`, discovered by that exact name. Its first
  form is `(ns build {…} (:require …))`; the attribute map names the project and its product and
  is read without evaluation. The `build` namespace of a project can never be required. Build
  files belong to the build system (HOMELAB-ADR-0010).
- **Vocabulary**: the build vocabulary is the library namespaces `build.*` (HOMELAB-ADR-0003),
  over a native interface of the engine whose rule functions come from the schemas that rule
  backends register. `system/build-engine` holds what every rule shares (`build.core`); each
  rules project holds the namespace of its rules (`build.rust` in `system/build-rules-rust`).
  No project exists for the vocabulary alone.
- **Targets**: a rule function returns a target value checked against its schema, with no effect.
  `deftarget` binds such a value to a definition of the `build` namespace, marked as a target and
  naming it. The engine collects the marked definitions; nothing else declares. Two targets are
  distinct by name even with equal fields. Within its file a target is referenced by value;
  elsewhere by its label. A value never named by `deftarget` cannot be referenced.
- **Exports**: `^{:export :product}` or `^{:export :public}` on `deftarget` exports a target;
  without it, the target is private to its project (HOMELAB-ADR-0003).
- **Declarations only**: each rule's schema validates language values and declaration bundles
  alike; `nil`, functions, ratios and doubles never become field values unless a schema accepts them.
- **Purity and limits**: evaluation has no capability. Explicit time and memory limits, given
  directly or by a named policy, cover each build file and each namespace it requires. After an
  error or an exceeded limit, a build file contributes no declaration.
- **Globs**: `glob` returns an opaque value that the engine core resolves within the package; it is
  never a list of paths.
- **Provenance**: the files an evaluation read join watch coverage and diagnostics. Their bytes
  never enter an action key; reuse follows normalized declarations (BUILD-ADR-0002).
- **Comparing revisions**: each revision is evaluated and resolved by an engine built from it, which
  emits a versioned summary of its resolved graph: for each target, its normalized declaration,
  resolved dependencies, resolved inputs with their references, and the identity of its rule's
  implementation. `affected` compares two summaries as it compares two graphs. If their formats
  differ, every target is reported affected, with the reason.
- **Toolchain catalog**: a data file (SEXP-LANG-ADR-0001), never evaluated.
- **Description**: the engine describes registered schemas with the language's description of
  namespaces.

## Rejected alternatives

- Data-only build files without imports: fields repeat and a policy cannot be referenced.
- Registration while evaluating: declarations would need an implicit context and could hide in library calls.
- A separate list of targets: a second enumeration to keep in step with the definitions.
- Public definitions as targets: it would overload the privacy of definitions between namespaces.
- An entry function given a declaration capability: heavy for files that need no parameter.
- A separate project metadata file: a second file for what the `ns` form already carries as data.
- Comparing declaration bundles alone: resolved inputs and edges would escape the comparison.
- Reading both languages to compare revisions: two readers to maintain forever.
- Expanding globs to paths: a build file could enumerate the workspace and generate targets from it.
- Build files in OCaml: they must be compiled and reach the whole standard library.

## Consequences

- A change to the language converts the snapshot's build files in the same change.
- Identical declarations can resolve to different inputs; an evaluation never proves a list of files.
- Rules whose recipes are written in the language need their own decision.

## Verification

- A valid file yields the same declarations whatever files sit beside it, given the same imports.
- The same invalid field is refused from a build file, from a library and from a bundle.
- Two targets with equal fields keep distinct labels; referencing an unnamed target value is refused.
- Factor fields into a library: summaries and action keys do not change; a comment edit runs nothing.
- `affected` from two summaries equals `affected` on the same revisions with one engine.
- A catalog containing code is refused as data; a nested package around a source changes
  resolution, not declarations.
