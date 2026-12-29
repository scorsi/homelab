---
id: M0006
title: The package manager installs hlab-build from the store
status: closed
products: [BUILD, CONTENT-ADDRESSED-STORE, PACKAGE]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0005, HOMELAB-ADR-0010, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002, CONTENT-ADDRESSED-STORE-ADR-0003, SEXP-LANG-ADR-0002, BUILD-ADR-0002, BUILD-ADR-0003, BUILD-ADR-0001]
created: 2026-12-19
opened: 2026-12-23
closed: 2026-12-24
reference-revision:
---

# M0006 — The package manager installs hlab-build from the store

## Goal

From a clean checkout, the owner prepares a candidate that contains the `hlab-build` package and
installs it into an empty target root from a store alone. The installed `hlab-build` runs with the
workspace, the bootstrap run and the building store hidden. A candidate whose requirements are
unmet, or whose closure misses an object, is refused before anything is installed.

Product and project names below are proposals, settled when each project is created.

## Language, product and deferrals

- **The language makes possible**: packages and profiles declared with `deftarget` and the package
  vocabulary of `system/package-lang`, a library of the language.
- **The product verifies**: requirement satisfaction and closure completeness before installation;
  an independent import of the installed root reproduces the package tree.
- **Still deferred**: generations, boot, images, third-party recipes, collection, the store daemon,
  delivery and any version solver.

## Scope

In:

- A package backend (proposed `system/package-manager`, product `package`) whose schemas the build
  engine registers: package targets, in the build file of the project that builds the software,
  reference the targets they contain (by value in the same file, by label elsewhere), lay out their
  outputs and name installed commands, which start with `hlab-`; profile targets select packages,
  name the platform and state which platform capabilities the target provides.
- `system/package-lang`: the package vocabulary as library namespaces over the backend's forms.
- Runtime requirements promised by rule backends with their artifacts. The OCaml backend states that
  a relocatable distribution needs its five files side by side and a POSIX shell at `/bin/sh`.
  Requirements belong to resolved specifications, never to action keys.
- Store C ABI additions: publish a tree, publish and read a node, compute a closure, materialize a
  tree, with the C caller and OCaml binding tests.
- Versioned package and candidate node formats, with known-answer vectors.
- Proposed commands: `hlab-build candidate` (evaluate, build missing outputs through the normal
  build path, write package and candidate nodes) and `hlab-package install` (check a candidate in a
  store and materialize it into a new root, without the build engine).

Out: generations, activation, rollback, boot entries; images; recipes under `packages/`; store
roots and collection; any resident manager; version solving.

## Prerequisites

- M0005 closed.
- A PACKAGE ADR, accepted at opening, that formalizes the backlog decisions on packages and
  candidates and the contracts below.

## Contracts to settle

Proposals for the PACKAGE ADR, which decides them.

- Package declarations live with the software they package; `packages/` stays for software from
  outside the repository (HOMELAB-ADR-0004).
- A package references targets, never workspace paths; the engine resolves and builds them once,
  and the package manager never resolves the graph.
- A runtime requirement has one source: the backend that produced the artifact. A profile states
  its platform and the capabilities its target provides explicitly. A profile's platform selects
  toolchains; it is not a rule field, which build files never name (register, 2026-12-15).
- A package node carries name, platform, requirements and layout in its payload and references its
  tree and required packages; a candidate node carries the profile, the platform, an explicit source
  revision and the resolution of every requirement, and references its packages. No reference hides
  in a payload (CONTENT-ADDRESSED-STORE-ADR-0001).
- The store's closure does not open blobs (`bc096e5:foundation/content-addressed-store/src/verify.rs:82`):
  installation verifies every blob it materializes before it publishes the new root.
- `hlab-build` and `hlab-package` register the same backends; a test compares their bundles.

## Steps

1. Store ABI and binding tests.
2. Requirements on artifacts, and the OCaml relocatable requirement.
3. Package and profile schemas, `package-lang`, node formats with vectors.
4. `hlab-build candidate`, then `hlab-package install`.
5. Acceptance cases and the demonstration.

## Acceptance criteria

1. `hlab-build candidate` for a profile that contains `hlab-build` and declares a POSIX shell writes a
   candidate whose closure holds exactly the candidate, the package node, its tree and the five
   distribution files; their references equal those `hlab-build build` restores for
   `build-cli:hlab-build`.
2. Repeating `candidate` with unchanged inputs executes no action and yields the same reference.
3. `hlab-package install` into a new directory, from a store holding only the closure, produces a
   root whose import into a fresh store yields the package tree's reference. In a private mount
   namespace hiding the checkout, the run and the building store, the installed `hlab-build`
   evaluates a fixture workspace into a bundle byte-identical to the building engine's.
4. A profile without the POSIX shell capability is refused by `candidate`, naming the requirement,
   the package and the artifact that needs it; no candidate is written.
5. Without one blob of the package tree in the store, `install` fails before the root exists and
   names the object and the path that needs it; a missing tree or node fails the same way.
6. An unprefixed command, a reference to another project's unexported target, a corrupted node and
   an unknown node format version are refused before any installation.
7. The store's C caller exercises every new ABI function, error path and release; the OCaml binding
   tests check ownership on error paths.
8. Package and candidate encodings match known-answer vectors from an independent encoder.
9. Editing a `package-lang` function that leaves declarations equal executes no action; one that
   changes a package's layout changes only that candidate.
10. `bootstrap/tests/handoff-replay.sh` passes with the package backend registered.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| A runtime requirement has one source | PACKAGE ADR | Criterion 4 names the producing artifact |
| No reference hides in a payload | CONTENT-ADDRESSED-STORE-ADR-0001 | Criteria 1 and 8 |
| The graph is resolved once, by the engine | BUILD-ADR-0002 | Criterion 1 |
| Nothing is installed from an incomplete closure | CONTENT-ADDRESSED-STORE-ADR-0002 | Criterion 5 |
| Installed names carry the prefix | HOMELAB-ADR-0003 | Criterion 6 |
| No secret in packages, candidates or logs | HOMELAB-ADR-0007 | Review and a scan of produced objects |

## Bootstrap

The seed lists the package backend's modules, as `hlab-build` registers it. `hlab-package` is built
by the engine.

## Demonstration

Proposed commands: `hlab-build candidate`, `hlab-package install`. Existing: `hlab-build build`,
`store-create` and the store's `cas-test-tool`.

## Evidence

Platform: `shosai`, NixOS, Linux 6.18.66 x86_64, pinned toolchains only.

### Prerequisites and starting state — `main` `2e49e7e`

Partial evidence: it records where the work starts; no criterion is complete.

- Revisions at the start: `main` `2e49e7e`, `milestones` `f241253`, `adr` `b07745e`, `docs`
  `20f071f`.
- Prerequisite "M0005 closed": its entry has `status: closed`, `closed: 2026-12-23`.
- Prerequisite "a PACKAGE ADR, accepted at opening": not held at the start. No `PACKAGE-ADR-*`
  existed on `adr` at `b07745e`. `PACKAGE-ADR-0001` is proposed at `adr` `1325d1a`, written by an
  agent from *Contracts to settle* and the backlog; it is not accepted. No code of the package
  backend is written before the owner accepts it. Step 1 does not depend on it.
- Ran by the orchestrator: from the clean checkout at `2e49e7e`,
  `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 20 `PASS` lines: engine 0 built on the
  restricted `PATH`; engines 1 and 2 executed 116 actions each with no hit and restored
  byte-identical files (one libtest duration normalised); the build suite passed with 1,829 `PASS`
  lines and no `FAIL` or `SKIP` line; the store suite, the action vectors, the warm build and the
  seven edits passed.

### Step 1 — store ABI version 4 and its OCaml binding, at `main` `7e65915`

Partial evidence, for criterion 7 only. `2e49e7e..7e65915` is 38 commits, each attributed: 17 by
the model that wrote the specification and the implementation, 21 by the model that wrote the
tests from the specification, before it saw the implementation.

- Specified (`7e65915`): `foundation/content-addressed-store/include/hlab-cas.h`, ABI version 4,
  and `docs/store.md`: `hlab_cas_put_tree`, `hlab_cas_put_node`, `hlab_cas_read_node`,
  `hlab_cas_closure`, `hlab_cas_materialize_tree`, the store-allocated buffer `hlab_cas_bytes`
  and the code `HLAB_CAS_ERR_MISSING`. One version 3 behaviour changes: an absent blob in
  `hlab_cas_materialize_blob` is `HLAB_CAS_ERR_MISSING`, where it was `HLAB_CAS_ERR_IO`. The
  binding is specified in `system/build-engine/src/store.mli` and `cas_ref.mli`.
- Code that exists (`7e65915`): the adapter in `foundation/content-addressed-store/src/c_abi.rs`,
  the located materialization error in `src/filesystem.rs`, and the binding in
  `system/build-engine/src/store.ml`, `store_stubs.c` and `cas_ref.ml`. No source file was added
  to the engine. Nothing calls the new operations yet outside the tests.
- Tests that exist (`7e65915`): `foundation/content-addressed-store/tests/caller.c` (every new
  function, each documented error code, the end of each message, outputs untouched on error,
  both count limits at their exact maximum, non-publication after a refused tree or node) and
  `tests/unit.rs` (a counting allocator: no allocation left after each operation and its
  releases, and the allocation failures that the store reports);
  `system/build-engine/tests/boundary.ml` with `tests/ownership.c` (round trips, and for each
  failing call no error object and no buffer left owned, including when copying a buffer into
  OCaml raises).
- Criterion 7 and criterion 10 as it stands before the package backend, ran by the orchestrator:
  from the clean checkout at `7e65915`, `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 20
  `PASS` lines: engines 1 and 2 executed 116 actions each with no hit and restored byte-identical
  files; the build suite passed with 1,831 `PASS` lines and `failures: 0`; the store suite ran 37
  Rust tests, the three `PASS` lines of the C caller, and the external check of the instance the
  caller leaves; the seven edits executed their expected lists, unchanged.
- Reviews: two cross-reviews of the first integration (the state of `90f11a5`, before a fixture
  correction since folded into `50903e8`), each by a model that wrote neither the code nor the
  tests. They reproduced four defects of the implementation or of its contract (the binding cut
  the store's message at 8,192 bytes, losing the path of a deep entry; the same pointer given
  for both outputs of `hlab_cas_read_node` leaked a buffer; an oversized name or symlink target
  could return the memory code instead of the invalid-argument code; an existing destination
  with an absent root tree was reported as a missing object) and, with 32 deliberate faults in
  the implementation, 19 that no test detected, some found by both. All four defects are fixed
  (`90f11a5..1cb1247`), each with a case that fails without the fix; the test author closed the
  undetected faults (`1cb1247..7e65915`) and reported each new case failing under its fault. The
  orchestrator reran two of those faults on `7e65915` (a tree published although a referenced
  object is absent; a buffer release that frees nothing): both are detected. The fixes were not
  reviewed again.
- Not tested: a closure whose size conflict involves the root itself, which no instance written
  through the store can hold.

### Step 2 — runtime requirements on artifacts, at `main` `a644d23`

Evidence of the agents' work for the scope item on requirements; no criterion is shown by this
step alone. `7e65915..a644d23` is 26 commits, each attributed: 14 by the model that wrote the
specification and the implementation, 12 by the model that wrote the tests from the
specification.

- Specified and implemented (`a644d23`): `system/build-engine/src/artifact.mli` (`requirement`,
  `Beside`, `Capability`, the `requirements` field, `check_requirements`),
  `system/build-engine/docs/rules.md`, section "Runtime requirements". Only the launcher of an
  OCaml relocatable distribution states any: its four siblings beside it and `posix-shell` at
  `/bin/sh` (`system/build-rules-ocaml/src/ocaml_rules.ml`). The OCaml implementation identity is
  `ocaml 2`; no action encoding, index entry, summary format or known-answer vector changed.
- Ran by the orchestrator on `shosai` (x86-64 Linux, NixOS): `bootstrap/tests/handoff-replay.sh
  WORK` from the tree of `a644d23` exited 0 with 20 `PASS` lines. `build --product build` of
  that tree with the engine of `2e49e7e` exited 0, and `build-engine:boundary` printed 58 `PASS`.
- Action keys: the implementer and the reviewer each built the tree of `7e65915` with the
  engine before the step, then with the engine after it, on one store, index and scratch: the
  second executed no action (110 hits for the product `build`). Their summaries differ by the
  24 occurrences of `ocaml 1` alone. Not rerun by the orchestrator.
- Review: one cross-review at `7ec5dba` by a model that wrote neither code nor tests
  reproduced one defect (an internal output that copies a promise kept its requirements and was
  executed and indexed), fixed in `d2ba249` with a case that fails before it; it found the key
  guarantee to rest on an obligation of backends that was not written, now stated in
  `rule.mli` and not enforced by the engine; and 12 of its 21 deliberate faults were not
  caught, each now failing a case. The orchestrator reran two faults on `a644d23` (the internal
  output check disabled; a consumed artifact's requirements changing its mode in the key): both
  are detected. The fixes were not reviewed again.
- Stated, for the owner to confirm: an empty list does not say that an artifact runs anywhere.
  Rust executables, C tests and OCaml binaries without the relocatable distribution are bound
  to their toolchain's absolute paths and state none.

### Steps 3 and 4 — package files, nodes, `candidate` and `install`, at `main` `7a1ecc0`

Evidence of the agents' work; the acceptance cases of step 5 and criterion 10 are not shown yet.
`2777f5f..7a1ecc0` is 116 commits, each attributed: 43 and 18 by the two models that
implemented, 38 by the model that wrote the tests from the documents, 17 by the model that
wrote the specifications.

- Built (`7a1ecc0`): `system/package-manager` (library: package host, `package.*` namespaces,
  node formats, preparation, installation) and `system/package-cli` (`hlab-package candidate`
  and `install`); `system/build-cli/package.sexp` declares the `hlab-build` package;
  `hlab-build artifacts` reports resolved artifacts with their requirements for a consumer
  project (`system/build-cli/docs/cli.md`); the store's ABI version 5 reads one level of a
  tree, and its OCaml binding lives in `foundation/content-addressed-store/ocaml` with its own
  test target.
- Ran by the orchestrator on `shosai` (x86-64 Linux, NixOS): `bootstrap/tests/handoff-replay.sh
  WORK` from the tree of `7a1ecc0` exited 0 with 20 `PASS` lines. At `245bee4`, an ancestor,
  `build --product build` and `--product package` with the engine of `2e49e7e` exited 0.
- Ran by the test authors and the second reviewer, not by the orchestrator: the acceptance
  script of `system/package-cli` exits 0 (53 `PASS` at `6aaae30`), with criteria 1, 2, 3, 5, 6
  and 9 as they read under Divergences, the installed `hlab-build` evaluating a workspace in a
  private mount namespace, and a matrix that fails each file system call of an installation in
  turn (1,656 injections, none leaving a wrong root or an unreported directory). The node
  codec matches 64 vectors written by an independent encoder from the format document.
- Reviews: two cross-reviews by a model that wrote neither code nor tests. The first, at
  `22d1bde`, reproduced six defects, the gravest an installation that published an empty root
  with exit 0 when a directory could not be read to its end; all are fixed with cases that fail
  before the fix, and 14 of its 18 deliberate faults that no test caught now fail one. The
  second, at `bd7b7e2`, reproduced no defect; three faults it planted were not caught and are
  covered after `7a1ecc0`. The fixes were not reviewed again.
- Found on the way and fixed with reproducing cases, although older than this milestone: the
  engine listed directories with a call that hides read errors (120 of 136 injected failures
  ended in a successful build, one with wrong action keys), and `--out` or `--trace` could be
  written into the store or the index.

### Step 5 — acceptance on the repository's own packages, and the replay, at `main` `01fb19a`

Evidence of the agents' work, for the owner to judge: the owner closes the milestone.
`7a1ecc0..01fb19a` is 18 commits, each attributed; `2e49e7e..01fb19a` is 199.

- Ran by the orchestrator on `shosai` (x86-64 Linux, NixOS): `bootstrap/tests/handoff-replay.sh
  WORK` from the tree of `01fb19a` exited 0 with 23 `PASS` lines in 1,706 s. Besides what it did
  before, engine 1 builds `--product package` from an empty store (97 actions, the six unit
  suites of `system/package-manager`), a second request executes nothing, and the acceptance
  script of `system/package-cli` passes with the restored engine and the restored `hlab-package`,
  its error-injection matrix included. The orchestrator ran nothing else at this revision.
- Criteria, as they read under Divergences, each a case of
  `system/package-cli/tests/acceptance/run.sh` unless said otherwise, written from the
  documents by a model that did not write the implementation:

  | Criterion | State |
  |---|---|
  | 1 | The candidate for `build-cli:hlab-build` has a closure of 2 nodes, 1 tree and 5 blobs, with the references `hlab-build build` restores. |
  | 2 | A second `candidate` executes no action and prints the same references. |
  | 3 | `install` from a store holding only the closure gives a root whose import is the tree's reference; the installed `hlab-build` evaluates a workspace to the same bundle with checkout, run and building store hidden. |
  | 4 | Not held: no capability can be stated or withheld (Divergences). The refusal that remains, an output missing beside its artifact, is a case. |
  | 5 | A missing blob, tree or node fails before the root exists, naming the object and the path. |
  | 6 | An unprefixed command, an unexported target, a corrupt node and an unknown format version are refused before any installation. |
  | 7 | Step 1, and for ABI version 5 the C caller and `content-addressed-store:ocaml-binding-test`. |
  | 8 | 68 vectors from an independent encoder (`system/package-manager/tests/vectors`). |
  | 9 | An edit of a `package.*` function that leaves declarations equal executes nothing and keeps the reference; one that changes a layout changes the candidate. |
  | 10 | The replay above, at a revision that holds both package files and builds `hlab-package`. |

- The repository declares two packages. `package-cli:hlab-package` requires
  `build-cli:hlab-build` and is laid out in a directory of its own: its candidate has a closure of
  3 nodes, 3 trees and 7 blobs, installs both distributions, and the installed pair prepares the
  same candidate as the building pair. Laid out flat, it is refused for a collision on
  `ld-linux-x86-64.so.2`.
- A package tree holds at most 1,048,576 entries, a bound of the format against a defect
  (`system/package-manager/docs/formats.md`, "The entries of a package tree"); reported by its
  author: a tree of 1,065,088 entries described by 64 objects is refused in 0.74 s with nothing
  written, and one of exactly the bound installs in 29 s with a peak of 480 MB.
- Demonstration, the commands of the acceptance script: `hlab-package candidate --config …
  --workspace … --revision … --platform x86_64-unknown-linux-gnu --hlab-build … --store …
  build-cli:hlab-build` prints `candidate REF`; `hlab-package install --store … --candidate REF
  --root DIR` prints `installed REF` (`system/package-cli/docs/cli.md`).
- Not reviewed a second time: the fixes that followed the two reviews, the entry bound, the
  package file of `hlab-package` and the replay's new steps.

## Divergences

The frozen text above is unchanged. `PACKAGE-ADR-0001` was accepted by the owner on 2026-12-23
and revised in place since (`adr` `c3209d7`).

- **Packages and profiles are not targets**: owner's decision, 2026-12-23: packaging is declared
  apart from building. A project that has something to install holds a `package.sexp` beside its
  build file; `deftarget` stays a build form, and package files reference build targets by label.
  The scope's "package targets, in the build file" and "profile targets" read as package and
  profile declarations of a package file. Rejected: packages declared with `deftarget`, which puts
  packaging in the build graph.
- **No `system/package-lang`**: owner's decision, 2026-12-23: the package vocabulary is the
  `package.*` namespaces under `system/package-manager/modules/` (register, 2026-12-22). Step 3
  and criterion 9 read "a function of a `package.*` namespace". Rejected: a project for the
  vocabulary alone.
- **`hlab-package candidate`, not `hlab-build candidate`**: owner's decision, 2026-12-23: the
  package manager is the host that evaluates package files and prepares candidates; it runs the
  build engine as a process, which resolves the referenced labels and builds what is missing.
  Criteria 1 and 2, step 4 and the demonstration read `hlab-package candidate`. Rejected: the
  engine evaluating package files, which makes `hlab-build` and the seed carry packaging.
- **No profile in the package vocabulary**: owner's decision, 2026-12-23: `defprofile` does not
  belong to the package manager, and a package names the packages it requires in `defpackage`.
  What a host or an image receives will be declared by what composes it. Consequence, not yet
  reviewed by the owner: `hlab-package candidate` takes the packages and the platform as explicit
  arguments, neither implied; "profile" in the scope, the contracts and criterion 1 reads as
  that request, and the candidate node carries it. Rejected: profiles kept in test fixtures
  only, a vocabulary with no owner in the repository.
- **No stated capability, criterion 4 not held**: owner's decision, 2026-12-23: what an artifact
  needs from outside its package is a dependency on a package (a shell is `packages/sh`, fetched
  and pinned), not a capability stated when a candidate is asked. No such package exists in
  this milestone, and no code is written that it would replace: until every package is
  declared, undeclared dependencies are assumed present, nothing is installed or declared for
  them, and the package file of `hlab-build` notes the missing ones in a comment. The OCaml
  backend still states its requirements (step 2), and the package node records them.
  Consequence, not yet reviewed by the owner: criterion 4 cannot be shown, since nothing can
  state or withhold a POSIX shell; "declares a POSIX shell" in criterion 1 has no object; the
  refusal that remains is an output missing beside the artifact that needs it. M0009's
  criterion on "the profile refused in M0006" loses its premise. Rejected: a statement of what
  the host provides outside packages, which is the code the owner does not want written.
- **No package backend registered by the engine**: owner's decision, 2026-12-23: `hlab-package`
  contains no engine and runs `hlab-build`; linking it was called a design error. The seed does
  not list package modules (section Bootstrap), and criterion 10 reads: the replay passes at a
  revision that holds the package files and builds `hlab-package`. Consequence, not yet reviewed
  by the owner: the contract "`hlab-build` and `hlab-package` register the same backends; a test
  compares their bundles" has no object, since `hlab-package` registers none; `hlab-build` gains
  a report of resolved artifacts with their requirements. `install` runs without the build
  engine, as the scope says.
- **Two projects, and a store that reads trees**: owner's decisions, 2026-12-23: the package
  product is a library, `system/package-manager`, and a command line, `system/package-cli`; the
  store's OCaml binding lives in the store's project (CONTENT-ADDRESSED-STORE-ADR-0004); and the
  store gains the reading of a tree, ABI version 5, which the scope's list of ABI additions and
  the evidence of step 1 do not name. The package node no longer carries "layout in its
  payload" (Contracts to settle): the layout is the tree, and the payload keeps what the tree
  does not say. Rejected: a node that lists its files, bounded by its 64 KiB payload.
- **A bound on the entries of a package tree, and a declared `hlab-package`**: owner's
  decisions, 2026-12-23. The bound (1,048,576 entries per package) replaces the limit that the
  64 KiB payload gave while a node listed its files. `system/package-cli/package.sexp` declares
  the package of `hlab-package`, in a directory of its own only because two relocatable OCaml
  distributions collide on their C runtime; a runtime package that both require is in the ADR
  backlog. Criterion 10 reads as the replay building the package product and passing its
  acceptance script; the edit variants still request the build product and the store only (not
  yet reviewed by the owner).
- **Prerequisite "A PACKAGE ADR, accepted at opening"**: the milestone was opened without it.
  Steps 1 and 2 rest on the frozen scope; nothing of the package manager is written before the
  owner accepts the ADR.

## Known limitations

- At this milestone's revisions the handoff replay needed `strace`. Since
  the twelfth landing of [M0007](./M0007-scenario-tests-in-the-common-language.md),
  the replay is removed and `sh bootstrap/gate.sh WORK` alone judges a
  landing, without `strace` (`29e5155f:system/test-cli/docs/gate.md:196-197`).

- `--revision` of `candidate` is recorded in the candidate node and verified by nothing.
- Two relocatable distributions laid out flat collide on the loader and the two shared
  libraries: the `hlab-package` package lives in a directory of its own.
- Several large packages in one candidate make memory grow with their total, which the bound on
  one package tree does not limit.
- The replay and the package acceptance script need `strace` on the host.
- Not corrected, read and not reproduced: `plan --emit-actions` is not checked against the
  store, nor `--index` against `--store`.
- The relocatable launcher is a shell script that finds its siblings through `$0`
  (`bc096e5:system/build-rules-ocaml/src/ocaml_rules.ml:349-365`): it needs `/bin/sh` and fails
  through a symbolic link.
- Installation writes a directory; it creates no generation.

## Unblocks

Scenario tests against an installed package (M0007), and images built from candidates (M0012).

## Review
