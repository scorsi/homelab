---
id: M0017
title: A landing judged by the test system, with the bootstrap out of the test path
status: proposed
products: [TEST, BUILD]
adrs: [HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0011, BUILD-ADR-0003, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened:
closed:
reference-revision:
---

# M0017 — A landing judged by the test system, with the bootstrap out of the test path

**Order**: this entry comes right after M0007 and before M0008. Its number is the next free
one; the index lists it at its place.

## Goal

A revision is judged by the test system, on what a build engine that exists has built. The
command that judges a landing is a program of the test product; it is given the build engine
and the toolchain roots explicitly, and starts nothing of `bootstrap/`. The bootstrap is a
seed, used when no build engine can build a revision, and no test, scenario or list of the
repository starts from it, goes through it or judges what it made (HOMELAB-ADR-0011).

M0007 delivered the scenarios and removed the shell tests, and left the judge of a landing as
`bootstrap/gate.sh`, whose second step runs the bootstrap. This milestone takes that frame
out; it writes no new test of a product.

## Scope

In:

- The landing command, a launcher in OCaml in `system/test-testkit` (proposed
  `test-testkit:gate`): it starts the builds of the products, the ownership program of the
  store, the ten suites of `test-testkit:checks` and the two requests to the test command, in
  that order, and stops at the first that fails. It asserts nothing. Its design is
  `system/test-cli/docs/landing.md`.
- Its inputs, each an argument without a default: the build engine of the revision, the build
  configuration with a `toolchain-root` line for each toolchain, the configurations of the
  package manager and of the two requests, the extraction of the revision and its name, the
  lists, the work directory.
- The lists `gate.labels`, `hidden.labels` and `on-demand.labels` move out of `bootstrap/`
  into the test product, with the list of the products whose native tests a landing builds.
- The scenario of the command's order moves from `bootstrap/test.sexp` to the test product
  and joins the gate's list.
- `build-systemtest:hidden-runs` loses its two rows of the engine of the seed; the hidden
  request hides each toolchain root whole. The row `seed` of `build-systemtest:handoff` is
  renamed: it shows that an engine builds itself to the same bytes, and says nothing of a seed.
- The scenarios left in `bootstrap/test.sexp` are all on demand. `bootstrap:chain` gains the
  row of the handoff criterion: the engine that the seed gives builds `build-cli:hlab-build`.
- `bootstrap/gate.sh` is removed. The documents follow: every sentence that says that a
  landing is judged by a script of the bootstrap, that a toolchain root "is" a run of the
  bootstrap, or that the first engine builds or tests the repository.

Out:

- The pins, the fetch and the update: they pass to the package system in M0010 (third-party
  sources) and M0011 (toolchains). Until then the scripts of `bootstrap/` fetch the
  toolchains, once on a host, and no landing starts them.
- Who runs the tests native to a language: the build engine runs them as actions
  (BUILD-ADR-0003). Whether the test command runs them instead is the open question of
  HOMELAB-ADR-0011; if the owner so decides, it is a milestone of its own.
- A gate that keeps its index of passes between landings: an idea of an exchange with the
  owner on 2026-12-28, with no decision.

## Prerequisites

- M0007 closed.
- HOMELAB-ADR-0011 accepted, with its amendments of HOMELAB-ADR-0006 (the handoff criterion)
  and of HOMELAB-ADR-0008 (the sixth item).
- The owner's word on the two scenarios `bootstrap:pins` and `bootstrap:zig-fetch`: on demand,
  as this entry assumes, or kept in the gate's list.

## Acceptance criteria

1. The landing command is built by a build engine from the workspace and judges a landing
   when it is given every input; one that is missing is refused, status 2, with nothing started.
2. **Nothing of the bootstrap is in a landing**: a landing passes on an extraction of the
   revision from which `bootstrap/tools/` and `bootstrap/steps/` were removed.
3. The scenario of the command's order is in the gate's list: the steps in their order, each
   with its arguments, and nothing started after a step that fails.
4. No file of `bootstrap/` is a list of scenarios or a launcher of tests. Every scenario of
   `bootstrap/test.sexp` is in the on-demand list.
5. No scenario of a landing runs or names the engine of a seed. `bootstrap:chain`, asked on
   demand, passes with its row of the handoff criterion.
6. Under each of the five planted mistakes of M0007's verification of the gate (a test of the
   language, a unit test of the store, a suite of `checks`, a scenario of the gate, a
   generation that differs), the command exits with 1 at the step that the design gives,
   and starts nothing after.
7. The landing of the reference revision passes with the engine of the landing before as the
   engine that exists; its evidence names that engine, the toolchain roots, and whether a
   seed was used.
8. The audit of 2026-12-29 is applied: each of its sentences on `main` is reworded or gone,
   and none of its rewordings says something that the code does not do.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The seed is outside the test path | HOMELAB-ADR-0011 | Criteria 2, 4 and 5 |
| No assertion outside the test system and its two native exceptions | HOMELAB-ADR-0011 | Review of the launcher's source; criterion 3 |
| A required choice is never implied | `AGENTS.md`, "No defaults" | Criterion 1 |
| The framework is checked from outside | HOMELAB-ADR-0008 | The suites of `checks`, started before the requests |

## Bootstrap

The seed is unchanged. It is used once in this milestone only if no kept engine can build the
revision, and the evidence then says so. `bootstrap:chain` is asked once, on demand.

## Demonstration

Three commands: the extraction of the revision; one build, by an engine that exists, of
`build-cli:hlab-build` and of the landing command; the landing command.

## Evidence

None yet.

## Divergences

None identified, provided HOMELAB-ADR-0011 is accepted.

## Known limitations

- A landing no longer shows that the repository builds from its pins on a host that has
  nothing, nor anything of the engine that the seed builds: by the owner's rule of 2026-12-29.
- The seed is exercised when it changes or is to be used. It may be found broken then.
- The native tests of five products are still five builds before the request.

## Carried from M0007

What the owner decided or deferred in M0007 that a later milestone must know.

| Item | The owner's word | Where it goes |
|---|---|---|
| The starts that `handoff` does not see: a test executable or an archiver started twice, and the order of the starts | « drop, mais log », 2026-12-29 | nowhere: a known limitation. The unit that would carry it is a tracer under two builds |
| Where `handoff` lives | `build-systemtest`, 2026-12-28, and he is not sure that it is the right place | stays; its section is written to move |
| The store's ownership check | one native program, 2026-12-27; « plus tard » for a second owner in an environment | proposed in M0009, with the rootfs environment |
| `minisign` on the workstation, and the signature of a Zig pin | `later`, 2026-12-27 | M0011, with the update of a pin by the package system |
| `third-party/`, its fetch and its shell test | « c'est du code temporaire qui sera ensuite géré par le package manager », 2026-12-27 | M0010 |
| Rust artifacts hold the scratch path in their debug information | later, 2026-12-27 | M0012, whose fifth criterion compares builds |
| The build engine cannot clear a scratch directory that holds a directory without write permission | outside the milestone, 2026-12-25 | not placed: a defect of the engine, for the owner |
| Tests are scenarios in the common language, in `system/<product>-systemtest`, asked of the test command by label | M0007 | every later entry: a check is a scenario of the gate's list, or on demand with its reason |
| What stays native | the language's native targets and their `.cases` corpora, 2026-12-27 and 2026-12-29; the test product judged from outside | HOMELAB-ADR-0011 |

## Unblocks

Every later milestone: their criteria name a landing, not a replay nor a script of the bootstrap.

## Review
