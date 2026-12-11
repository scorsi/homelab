---
id: KUMIKI-ADR-0001
title: Execute resolved build actions
status: accepted
importance: architectural
owner: KUMIKI
created: 2026-12-10
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005, KURA-ADR-0001, KURA-ADR-0002]
---

# KUMIKI-ADR-0001 — Execute resolved build actions

## Context

- A target is requested by name. Executing it requires concrete inputs, a toolchain and a platform.
  Deciding what a repository change affects requires knowledge of the build declarations; invoking
  the toolchain does not.
- The executor must work during bootstrap with an embedded store. It is a Zig library: native
  execution without a language runtime is its role under SEKKEIZU-ADR-0005.

## Decision

- The caller plans the work. For a repository build, Dandori resolves targets, orders their actions
  by dependency and requests execution when the inputs are known. Kumiki neither expands globs nor
  compares repository revisions.
- Kumiki executes the requested work using the selected toolchain, platform, options, inputs and
  execution environment. It does not choose a host compiler or inherit undeclared build settings.
- Kumiki drives Zig directly (`build-lib`, `build-exe`, `test`, or `zig cc` for C). A `build.zig`
  generated for editor tooling is not a build input.
- After the command succeeds and all declared outputs are present, Kumiki stores them in Kura
  and returns their references as a **provisional execution result**. Only Dandori may validate
  the attempt and publish the action-key-to-result association.
- A failed command or a missing declared output is an execution error. Rejecting a provisional
  result does not delete its objects from Kura.

## Rejected alternatives

- Have the executor discover affected targets: it would have to interpret the caller's build language.
- Let `zig build` plan the work: the Zig build graph would become a second source of dependencies.
- Report a toolchain cache hit as a build result: it does not establish that the outputs are available.

## Consequences

- A caller can use an output reference as an input to another action without knowing how it was built.
- Selecting tools and controlling the environment do not by themselves enforce a filesystem sandbox.

## Verification

- Build a library and run its tests with the selected Zig, with a failing host `zig` first on `PATH`.
- Force a nonzero tool exit and a missing output; neither attempt is reported as successful.
- Read a successful output back through Kura. Reject the attempt in the caller and check that the
  object is still readable and no reusable result has been published for the rejected attempt.
