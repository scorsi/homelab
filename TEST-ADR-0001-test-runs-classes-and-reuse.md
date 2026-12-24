---
id: TEST-ADR-0001
title: Test runs — contract, result classes and reuse
status: proposed
importance: architectural
owner: TEST
created: 2026-12-24
accepted:
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0005, HOMELAB-ADR-0008, BUILD-ADR-0002, BUILD-ADR-0003, PACKAGE-ADR-0001, TEST-ADR-0002]
---

# TEST-ADR-0001 — Test runs: contract, result classes and reuse

## Context

- The build engine runs tests as actions, and their results are validated and reused like any
  other (BUILD-ADR-0002, BUILD-ADR-0003). A test native to a language is a compile action and a
  run action; a system scenario is a run action (HOMELAB-ADR-0005). One contract must serve both.
- A run that did not pass must never be returned later as a result, yet what it wrote must stay
  readable: a failure that leaves nothing behind cannot be diagnosed.
- A product that is wrong, a run that broke, a deadline that passed and a host that cannot run the
  test are four different facts. A reader must tell them apart without reading logs.
- Some runs need something that not every host has, such as kernel namespaces or virtualisation.
  A required choice is never implied; what a result needs where it runs never enters an action
  key (PACKAGE-ADR-0001).
- The cache and the executor never interpret the semantics of a rule backend (BUILD-ADR-0002).

## Decision

- **Test run**: an action of one step that runs one test program, once. The `test` product
  (TEST-ADR-0002) owns this contract and the format of the result statement; the build engine
  executes it; every rule backend that runs a test emits it.
- **In**: the program, an executable output consumed by reference; its argument vector; its
  runtime inputs; its exact environment; its deadline; the host capabilities it requires.
  Everything but the capabilities is in the action's canonical bytes, hence in its key.
- **Out**: one class, the program's two streams and the result files that the run declares.
- **Classes**, exactly one for a run:

  | Class | Meaning |
  |---|---|
  | pass | The run reached its verdict, and what it tested holds. |
  | failure | The run reached its verdict, and what it tested does not hold. |
  | infrastructure error | The run broke before a verdict: nothing is known of what it tested. |
  | timeout | The deadline ended the run. |
  | unavailable | A host capability that the run requires is stated absent; nothing started. |

- **Result statement**: a result file of the contract in which a program states its own class,
  in a versioned text format laid out in a format document. A run declares it or not.
  - Without one, exit status 0 is a pass and every other end is a failure.
  - With one, the class is the stated one. A missing or malformed statement, or one that
    disagrees with the exit status, is an infrastructure error. The engine reads nothing else
    that a test program writes.
- **Reuse**: only a pass is validated and indexed (BUILD-ADR-0002). Every other class publishes
  no index entry, fails the request that asked for the run and leaves earlier results of the
  target, such as the compilation of a native test, reusable.
- **A run that did not pass is a result, not an execution error**: the engine reports its class
  and restores its streams and the result files that exist with the outputs of the request, as
  for a pass. A declared output that a pass lacks is still an execution error.
- **Host capabilities**: a capability is a name for something that the host must provide for a
  run to happen. The project that needs it defines the name.
  - The engine's configuration states each one as present or absent. A run that requires a
    capability that the configuration does not state is a configuration error.
  - The engine never probes. A capability stated present that the host lacks is an
    infrastructure error of the run that finds out.
  - On a miss, a required capability stated absent makes the run unavailable: the diagnostic
    names it, and nothing is materialised or started.
  - Capabilities accompany the action outside its canonical bytes and change no key. A pass in
    the index is reused whatever is stated: the statement says where a run can happen, not what
    it showed.
- **Deadline**: a duration after which the run must have ended, teardown and reporting included.
  It is an input like the arguments. A program that states its class enforces it on everything
  it starts, and states a timeout itself.
- **Host paths**: the engine gives each test run, outside its key, the paths of the host that
  what is tested must not see: the workspaces, the store, the index, the toolchain roots and the
  roots that namespaces are read from. They change what a run may reach, never what a pass means.

## Rejected alternatives

- Indexing a run that did not pass, with its class: a broken host would be remembered as a result.
- A failed run as an execution error with the end of one stream: its report would be lost.
- Classes as exit statuses reserved by the contract: native test frameworks own their statuses.
- The engine reading a scenario's report: the executor would interpret one backend's format.
- Probing the host for a capability: the same request would do different things silently.
- Capabilities in the action key: identical bytes and an identical pass would get several keys.
- An absent capability that skips the run and lets the request succeed: a request would pass
  without its tests.
- An absent capability that refuses an indexed pass: the pass was shown on the same inputs.
- The deadline outside the key: a pass under a long deadline would be returned for a short one.
- A separate result store for runs that did not pass: a second place to collect and protect.

## Consequences

- The engine gains what executes the contract: classes in its reports, results restored for a
  run that did not pass, capability statements in its configuration and the host paths. Its rule
  that every failed step is an execution error (BUILD-ADR-0003) no longer covers test runs.
- A test that passes one time in two is run again at each request until it passes; once
  indexed, its flakiness is hidden.
- A native test ended by a signal is a failure: without a statement, nothing tells a crash of
  the test from a negative verdict.
- What a run that did not pass wrote exists only in the output directory of its request.
- Two hosts whose configurations differ on a capability share keys, and so share passes.

## Open questions

- The engine ending a test program that outlives its deadline, and with it the deadlines of
  native tests, which nothing bounds until then: with the first milestone that needs a watchdog
  in the engine.
- Native tests that state their class, to tell a crash from a failure: with that same milestone.
- Whether a remote or shared index needs the capability statements of the host that passed:
  with the first index shared between hosts.

## Verification

- A known-bad corpus yields each class; a harness that does not link the test product reads the
  classes from the result statements and from the engine's report.
- Fail a run, then ask again with unchanged inputs: it runs again. Pass it, then ask again: a hit.
- State a required capability absent: no execution request appears in the trace, the request
  fails naming the capability, and nothing is indexed; state it present: the run executes.
  Remove the statement: a configuration error.
- Change a capability statement or a host path: no action key changes.
- Remove or corrupt the statement of a run that declares one, or make it disagree with the exit
  status: an infrastructure error, never a pass.
- A run that did not pass restores its streams and result files, and publishes no index entry.
- The format of the result statement matches known-answer vectors written without the test
  product.
