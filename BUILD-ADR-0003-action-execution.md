---
id: BUILD-ADR-0003
title: Execute actions inside the build engine
status: accepted
importance: architectural
owner: BUILD
created: 2026-12-11
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [BUILD-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0005, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0003, HOMELAB-ADR-0011, TEST-ADR-0001]
---

# BUILD-ADR-0003 — Execute actions inside the build engine

## Context

- A planned action has concrete inputs, a toolchain, a platform, options and an environment.
  Running it requires neither build declarations nor knowledge of the backend.
- Execution must work on a host that has no service: the store is embedded.
- Other components (the package manager, later services that compile) need builds too; their results
  must be validated exactly like a developer's.

## Decision

- Execution is a module of the build engine, in its process. Planning and validation stay with the
  caller module (BUILD-ADR-0002); execution neither expands patterns nor compares workspaces.
- An action runs the closed sequence of steps described by its canonical bytes. A step runs the
  toolchain's launcher, verified against the action's runner reference, a file produced by an
  earlier step in that action, or an executable output it consumes by reference, such as a compiled
  test. Steps take their arguments and exact environment from the action;
  they inherit nothing from the engine's environment.
- Materialise inputs and consumed outputs from the store in a fresh private directory at the same
  path for every action on that scratch. An exclusive scratch lock covers only that action's
  execution, including preparation, store publication and tracing. Builds sharing scratch wait for
  one another's actions, not whole builds. Release the lock before validation and index
  publication; a cache hit does not lock or clean scratch.
- Scratch cleanup never deletes the effective workspace, store, index, output or trace paths.
  Temporary files and tool caches stay in the private action directory, never in the toolchain
  root, which may be read-only.
- The engine never chooses a host compiler and never adds toolchain arguments: the launcher selected
  by the configuration chooses the linker and other toolchain details. The Linux base shell and
  utilities are trusted platform inputs outside toolchain identity.
- After all steps succeed and every declared output is present, publish the outputs in the store
  and return a **provisional result**. Only validation makes it a build result.
- A failed step, a signal or a missing declared output is an execution error. Report the status
  and the end of the diagnostic stream; a failing tool never ends the engine's process.
- A test native to a language is compiled by an action, whose output is its executable. The engine
  runs no test: the test product runs that executable (TEST-ADR-0001), so a run that fails leaves
  the compilation reusable.
- Every request and outcome is appended to an execution trace, so tests can count what ran.
- Any component that needs a build goes through the build engine and the same result validation.

## Rejected alternatives

- A separate executor library with its own C ABI: a second contract for modules with no trust boundary.
- An executor service: a local build would need a running daemon.
- A tool's own build system (`cargo`, `dune`) plans the work: its graph would be a second source of dependencies.
- Report a toolchain's own cache hit as a result: it does not establish that the outputs are available.

## Consequences

- A caller can use an output reference as an input to another action without knowing how it was built.
- The engine is not a sandbox: controlling tools, environment and scratch does not isolate filesystem access.
- Each build executes actions sequentially.

## Open questions

- Sandboxing and parallel execution: decided with the first milestone that needs them.

## Verification

- Build a library and its test executables with the configured toolchain, with a failing host
  compiler first on `PATH`.
- Run concurrent builds on the same effective scratch: their action executions do not overlap.
  Check that path aliases cannot expose protected paths to cleanup and that a read-only toolchain works.
- Have the test product run a test that fails, then ask again with unchanged compile inputs: the
  compilation is reused.
- Force a nonzero tool exit and a missing output; neither attempt is reported as successful, and the
  engine continues with independent targets.
- Read a successful output back through the store. Reject the attempt and check that the object is
  still readable and that no reusable result is published for it.
- Refuse a changed launcher, or a step whose program is neither the launcher, an earlier step's output
  nor a consumed executable output.
