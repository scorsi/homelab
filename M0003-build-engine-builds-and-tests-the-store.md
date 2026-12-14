---
id: M0003
title: The build engine builds and tests the content-addressed store
status: closed
products: [BUILD-ENGINE, CONTENT-ADDRESSED-STORE]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, BUILD-ENGINE-ADR-0001, BUILD-ENGINE-ADR-0002, BUILD-ENGINE-ADR-0003, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002, CONTENT-ADDRESSED-STORE-ADR-0003]
created: 2026-12-11
opened: 2026-12-11
closed: 2026-12-14
reference-revision:
---

# M0003 — The build engine builds and tests the content-addressed store

## Goal

From a clean workspace, the build engine, at `system/build-engine`, builds the content-addressed store
and runs its tests. It reuses valid results on a second run and executes only the necessary actions
after a change.

## Scope

- The build engine in OCaml: the build-language interpreter, graph resolution, `affected`, planning,
  action keys, the action index, in-process execution and validation against workspace watches. It
  calls the store through its C ABI.
- Rust build rules (`rust-library`, `rust-staticlib`, `rust-binary`, `rust-test`) with the link matrix
  of the language document, and the store's build file.
- Out: parallel execution, sandboxing, user-defined rules, cross-project aliases, rules for OCaml or C,
  the package manager and the version control system.
- No cache of evaluated build files. Reevaluating a declaration does not prevent reuse of a validated
  action result.

## Acceptance criteria

1. A language-independent acceptance suite drives only the command line. Its expected targets, actions
   and outputs come from oracles independent of the build engine: direct `rustc` runs, the store's own
   reads, and launchers that count their own invocations.
2. With empty caches, `content-addressed-store:build` produces the library and
   `content-addressed-store:test` runs the store's suite. Run again with unchanged inputs: no action
   runs, no input is stored, and the outputs are restored.
3. Change only a test input: the test runs and no independent target is recompiled. Change only a
   build-file comment: no action runs. In a separate fixture, change a producer so it runs but emits
   identical bytes: its consumer does not run.
4. Create a nested package that takes an unchanged file out of a parent glob. Comparing base and head
   identifies the parent target and its consumer, but not an unrelated target. Changing the runner used
   by every action invalidates reuse for all of them.
5. Change a watched input during a controlled execution. No cache entry or successful build is reported
   for that attempt. A retry on stable inputs succeeds.
6. The canonical bytes and action keys match published known-answer vectors computed by an encoder
   independent of the build engine.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| An available blob is not proof of a valid action result | BUILD-ENGINE-ADR-0002, -0003 | Invalidate an in-flight attempt; inspect the action index and retry |
| A tool failure returns to the caller without ending the process | BUILD-ENGINE-ADR-0003 | A failing target next to an independent one that succeeds in the same build |
| A consumer reuses its result when its input references are unchanged | BUILD-ENGINE-ADR-0002 | Change the producer key while keeping its output bytes identical |
| A change in package boundaries can change inputs without changing any source bytes | BUILD-ENGINE-ADR-0001, -0002 | Compare both graphs against the expected affected targets |
| An evaluation needs both explicit limits and contributes no partial declarations | BUILD-ENGINE-ADR-0001 | Omit each limit; exceed each separately; inspect the errors and the graph |
| Inputs are stored only when an action runs | BUILD-ENGINE-ADR-0002 | Count store objects after a hit and after a miss |
| A crash may lose work, never manufacture a hit | BUILD-ENGINE-ADR-0002 | Kill index publication at each step, reopen and check every reported hit |
| The store's ABI is used according to its ownership rules | CONTENT-ADDRESSED-STORE-ADR-0003 | Boundary test with wrapped ABI functions |

## Bootstrap

The bootstrap of M0001 and M0002 builds the store's static library with the pinned `rustc`, then the
build engine with the pinned `ocamlopt`, both linked by `zig cc` against the pinned C runtime. The
build engine then builds the store's targets from the workspace.

## Demonstration

From a clean checkout, replay criteria 2–5 with the acceptance suite. Keep the action trace for each
step and verify the returned artifacts independently.

## Evidence

Platform: `shosai`, NixOS 26.05, Linux 6.18.66 x86_64, pinned toolchains only, in clean checkouts.
`run` is the run directory of `bootstrap/tools/build.sh`, which holds `libcontent_addressed_store.a`
and `build-engine/hlab-build`; `rustc` is `$run/rust/run.sh`.

- `9ef1174`: the interpreter tests built by `system/build-engine/build --language-tests` passed.
- `686d9df`: `system/build-engine/tests/check` (interpreter tests, then the ABI boundary test:
  success, tool failure, success and store error ownership in one process) and
  `tests/vectors/check` passed.
- `5b790da`:
  - `bootstrap/tests/build-replay.sh "$W"` built the store's library and `hlab-build` on a
    restricted `PATH`, and the produced engine evaluated the checkout's build files.
  - `system/build-engine/tests/check "$run" "$lib" "$tool" "$rustc" "$W"` exited 0.
  - `tests/vectors/check "$run/build-engine/hlab-build" "$W"`: 4 of 4 vectors.
  - `tests/acceptance/run "$run/build-engine/hlab-build" "$rustc" "$run" "$tool" "$W"`: 201 PASS
    lines and `failures: 0`, covering criteria 2 to 6 through the cases `vectors`, `store`,
    `neighbours`, `producer`, `nested`, `links`, `failure`, `live`, `crash`, `limits` and `language`.

The known-answer vectors were recomputed for the `HBLD` header and the
`homelab-build-engine-action-key` prefix: the action bytes were edited as hexadecimal, and the keys
hashed with the store's BLAKE3. The same method reproduces the four keys of the previous prefix.

## Divergences

None identified against the applicable decisions.

## Known limitations

- There is no rule for OCaml: the build engine cannot rebuild itself, so the bootstrap handoff
  criterion of HOMELAB-ADR-0006 is not met.
- Every requested output is restored into `--out` on every build, even on a full hit. Rust static
  libraries embed the standard library, so this costs several megabytes per target.
- Contract questions left open: whether inputs under `.git` are allowed by a literal path or a glob;
  how names are escaped in report lines; whether `:gen` and `p:gen` should be merged into a single
  link instead of being two declared strings that resolve to the same target.
- Execution is sequential and not sandboxed.
- Cross-project labels are rejected: there is no alias mechanism yet.
- Linux x86_64 only.

## Review
