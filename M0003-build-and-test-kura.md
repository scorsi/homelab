---
id: M0003
title: Dandori and Kumiki build and test Kura
status: opened
products: [DANDORI, KUMIKI, KURA]
adrs: [SEKKEIZU-ADR-0003, SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005, SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0007, SEKKEIZU-ADR-0008, DANDORI-ADR-0001, DANDORI-ADR-0002, KUMIKI-ADR-0001, KUMIKI-ADR-0002, KURA-ADR-0001, KURA-ADR-0002]
created: 2026-12-11
opened: 2026-12-11
closed:
reference-revision:
---

# M0003 — Dandori and Kumiki build and test Kura

## Goal

From a clean workspace, build Kura and run its tests through Dandori and Kumiki. Reuse valid
results on a second run and execute only the necessary actions after a change.

## Scope

- One end-to-end milestone: integrate the embedded Kura library target first, then its test kit.
- Compare a Racket core and an experimental OCaml core on that same job. Both use the same
  restricted Racket evaluator in process and the same Kumiki library through its C ABI.
- Parallel scheduling, user-defined shared build rules and changes to Tsutsumi or Kiseki are out of scope.
- M0003 does not cache compiled build files. Reevaluating a declaration does not prevent reuse of
  a validated action result; measure evaluation cost separately in the comparison.
- The comparison does not admit a language to the repository or replace the accepted
  Racket-to-Kumiki production binding.

## Acceptance criteria

1. Both variants run the same language-independent acceptance suite. The expected targets, actions
   and outputs are specified before implementation; agreement between variants alone is not an oracle.
2. With empty caches, `kura:build` produces the library and `kura:test` runs the Kura suite. Run
   again with unchanged inputs: no execution request reaches Kumiki and the outputs can be restored.
3. Change only a test input: the test runs and no independent target is recompiled. Change only a
   build-file comment: no action runs. In a separate fixture, change a producer so it runs but emits
   identical bytes: its consumer does not run.
4. Create a nested package that takes an unchanged file out of a parent glob. Comparing base and
   head identifies the parent target and its consumer, but not an unrelated target. Changing the
   runner used by every action invalidates reuse for all of them.
5. Change a watched input during a controlled execution. No cache entry or successful build is
   reported for that attempt. A retry on stable inputs succeeds.
6. Deliver a replayable comparison and the owner's assessment, with the measurements below.

## Comparison protocol

- Use the same fixtures, platform, toolchain inputs and Kumiki revision. Run each variant with its
  own empty cache and then its own populated cache. Check the action traces alongside the timings.
- Measure core-only time and peak memory on identical evaluated declarations, then end-to-end time
  and peak memory on Kura and synthetic graphs of 3,000 and 30,000 targets. Record the number of
  build files as well as targets so evaluator cost is visible.
- Record time to build each variant, the size of the whole runnable distribution and which extra
  bootstrap inputs it requires. A core binary alone is not a deployable Dandori.
- Have the owner review the same rule change in both cores before seeing the performance figures.
  Record defects caught by the common suite and the implementation order. Keep the measurements
  distinct from the eventual language decision.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| An available blob is not proof of a valid action result | DANDORI-ADR-0002, KUMIKI-ADR-0001 | Invalidate an in-flight attempt; inspect the action index and retry |
| A tool failure returns to the caller without ending the process | KUMIKI-ADR-0002 | In one process, issue a failing request followed by a successful one |
| A consumer may reuse its result when its input references are unchanged | DANDORI-ADR-0002 | Change the producer key while keeping its output bytes identical |
| A change in package boundaries can change inputs without changing any source bytes | DANDORI-ADR-0001, DANDORI-ADR-0002 | Compare both graphs against the expected affected targets |
| An evaluation needs both explicit limits and contributes no partial declarations | DANDORI-ADR-0001 | Omit each limit; exceed each separately; inspect the errors and the graph |
| Both cores produce the specified canonical bytes and action key | DANDORI-ADR-0002 | Check both against the same published format vectors |
| A crash may lose work, never manufacture a hit | DANDORI-ADR-0002 | Interrupt index publication, reopen and check every reported hit against the expected result |

## Bootstrap

Start from the bootstrap's pinned Zig and Racket toolchains and M0002's embedded Kura. Record the exact steps and
inputs needed for each variant, including how the experimental compiler is supplied. Distinguish
an experimental run from a clean bootstrap of the delivered tool.

## Demonstration

From the same clean checkout, replay criteria 2–5 for each variant. Keep the action trace for
each step and verify the returned artifacts independently. Run the comparison separately.

## Evidence

## Divergences

## Known limitations

## Review
