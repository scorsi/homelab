---
id: M0008
title: Build rules written in the common language, starting with Zig
status: proposed
products: [BUILD]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0005, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0002, BUILD-ADR-0003, BUILD-ADR-0001, HOMELAB-ADR-0011]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0008 — Build rules written in the common language, starting with Zig

## Goal

A new compilation rule can be written in the common language without changing the engine. The
engine plans its actions by evaluating the rule's pure recipe, then validates them exactly like
those of its OCaml backends. The first rules are a static Zig executable and a Zig test; they build and test the static launcher that M0009 puts into relocatable distributions.

## Language, product and deferrals

- **The language makes possible**: rule definitions (schema as data, toolchain name, input
  selection, promised exports, checks and a recipe that returns stages of actions) in
  `build.*` namespaces.
- **The product verifies**: actions from a language rule are closed, keyed and validated like any
  other; a change to a rule's code reruns exactly the actions it changes.
- **Still deferred**: porting the existing Rust, OCaml and C backends, which stay in OCaml.

## Scope

In:

- A rule host in `system/build-engine`: it evaluates a language rule's selection, exports, checks,
  recipe and discovery continuations with resolved sources, dependency artifacts and the platform as
  values, under limits and with no capability, and turns the returned stages into actions through
  the existing validation.
- `build.zig`, in a new rules project made of modules only (proposed
  `system/build-rules-zig`): `zig-executable` and `zig-test`, with the `zig` toolchain added to
  the catalog as data, using the Zig toolchain as the repository provides it when the entry
  opens (the interim catalog and its pin, or its recipe after M0011), and private caches in
  each action. No pin and no fetch is added to `bootstrap/`.
- The launcher (proposed `system/build-launcher`): static and libc-free; it resolves its own file
  without `/bin/sh` or `/proc`, through symbolic links, clears the loader's variables and starts the
  bundled loader with today's arguments. Built and tested here, used in M0009.

Out: other rule kinds; aarch64 packages; distributing the launcher.

## Prerequisites

- M0017 closed: a landing is judged by the test system, and the criteria below name it.
- An ADR that admits Zig for static executables outside a userland (open question of
  HOMELAB-ADR-0005), or the owner's choice of a `no_std` Rust launcher built by a rule in the language.
- A BUILD ADR, accepted at opening, for rules written in the language and the guarantees below.

## Contracts to settle

Proposals for that BUILD ADR.

- A language rule names its toolchain; build files still name neither toolchain nor platform.
- Recipes are pure and bounded per target. Their output is data that the engine validates into
  closed actions: programs are the launcher, an earlier step's output or a consumed executable;
  arguments are atoms; inputs are resolved slots and selected sources; outputs are declared.
- Discovery continuations are pure and may only add actions of the same target.
- Action keys come from canonical bytes only. Because a rule's code can change actions without
  changing declarations, `affected` also compares the import closure of each language rule's
  namespace for the targets that use it.
- Declaration bundles name a language rule by its qualified name; decoding one loads that rule's
  namespace to validate its fields.

## Acceptance criteria

1. The launcher and its Zig tests build through `build.zig` with no OCaml change to any rule
   backend after the rule host exists. The test is compiled by an action, and run as the native
   tests of the repository are run when the entry opens: an action of the build today
   (BUILD-ADR-0003), a run of the test command if the owner so decides (HOMELAB-ADR-0011, open
   question). A failing run leaves the compilation reusable.
2. A recipe that returns an unknown program, an undeclared output, an unresolved mount or a step
   reading the workspace is refused before execution, located in the rule's source.
3. Editing the Zig rule so that its actions change reruns exactly those actions, and `affected`
   lists the targets that use it; an edit that leaves the actions equal executes nothing.
4. Zig actions read declared sources only, including files named by `@embedFile`; an undeclared
   file makes the compilation fail.
5. The launcher builds for `aarch64-linux` as a compile-only action; no other target is accepted.
6. The launcher's behaviour matches the shell launcher's on the scenario
   `build-systemtest:distribution`, through a symbolic link, and from a path with spaces and
   list separators.
7. Criteria 2 to 6 are scenarios of `system/build-systemtest`, in the gate's list. A landing of
   the reference revision passes, with `build-systemtest:handoff` in its list; if the engine
   of the landing before cannot read the rules of this revision, the evidence says that a
   seed was used.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The executor never interprets rule semantics | BUILD-ADR-0002 | Criterion 2 |
| A rule determines its toolchain | Register, 2026-12-15 | Catalog and rule review |
| Keys follow actions, not code | BUILD-ADR-0002 | Criterion 3 |

## Bootstrap

The seed is unchanged: it builds the store and the engine without any rule of the language. No
landing goes through it.

## Demonstration

Proposed: the rule definitions and `hlab-build build build-launcher:...`.

## Evidence

None yet.

## Divergences

None identified, provided the Zig and rule ADRs are accepted.

## Known limitations

- Interpreted recipes plan more slowly than OCaml backends.
- Zig remains pre-1.0; each upgrade is explicit and may require code changes.

## Unblocks

Shell-free distributions (M0009), the stage-one init (M0012), and future rules (archives, protobuf).

## Review
