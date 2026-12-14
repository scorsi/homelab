---
id: BUILD-ENGINE-ADR-0003
title: Execute actions inside the build engine
status: accepted
importance: architectural
owner: BUILD-ENGINE
created: 2026-12-11
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [BUILD-ENGINE-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0005, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0003]
---

# BUILD-ENGINE-ADR-0003 — Execute actions inside the build engine

## Context

- A planned action has concrete inputs, a toolchain, a platform, options and an environment.
  Running it needs none of the build declarations.
- Execution must work during the bootstrap, with an embedded store and no service.
- Other components (the package manager, later services that compile) need builds too; their results
  must be validated exactly like a developer's.

## Decision

- Execution is a module of the build engine, in its process. Planning and validation stay with the
  caller module (BUILD-ENGINE-ADR-0002); execution neither expands patterns nor compares workspaces.
- An action runs exactly what its canonical bytes describe:
  - inputs and consumed outputs are materialised from the store into a fresh directory, at a path
    that is the same for every action;
  - the toolchain's launcher runs with an argument vector derived from the action only, and exactly
    the action's environment; nothing is inherited from the engine's process;
  - the launcher's bytes must match the runner reference in the action, or the action is refused.
- The engine never chooses a host compiler and never adds toolchain arguments: the launcher selected
  by the configuration chooses the linker and everything else that belongs to the toolchain.
- After the command succeeds and every declared output is present, the outputs are published in the
  store and returned as a **provisional result**. Only validation makes it a build result.
- A failed command, a signal or a missing declared output is an execution error, reported with the
  status and the end of its diagnostic stream. A failing tool never ends the engine's process.
- Every request and outcome is appended to an execution trace, so tests can count what ran.
- Any other component that needs a build goes through the build engine: its command now, possibly a
  resident service later.

## Rejected alternatives

- A separate executor library behind its own C ABI: a second contract and lifecycle between two
  modules that share a process and have no trust boundary.
- An executor service: a local build would need a running daemon.
- A tool's own build system (`cargo`, `dune`) plans the work: its graph would become a second source
  of dependencies.
- Report a toolchain's own cache hit as a result: it does not establish that the outputs are available.

## Consequences

- A caller can use an output reference as an input to another action without knowing how it was built.
- Selecting tools and controlling the environment do not by themselves enforce a filesystem sandbox.
- Actions run one at a time until parallel execution is decided.

## Open questions

- Sandboxing and parallel execution: decided with the first milestone that needs them.

## Verification

- Build a library and run its tests with the configured toolchain, with a failing host compiler
  first on `PATH`.
- Force a nonzero tool exit and a missing output; neither attempt is reported as successful, and the
  engine continues with independent targets.
- Read a successful output back through the store. Reject the attempt and check that the object is
  still readable and that no reusable result is published for it.
- Change the launcher's bytes: the action is refused.
