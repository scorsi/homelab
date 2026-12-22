---
id: SEXP-LANG-ADR-0001
title: Common language — syntax, semantics and evaluation
status: accepted
importance: architectural
owner: SEXP-LANG
created: 2026-12-19
accepted: 2026-12-22
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0005, SEXP-LANG-ADR-0002, BUILD-ADR-0001]
---

# SEXP-LANG-ADR-0001 — Common language: syntax, semantics and evaluation

## Context

- One language serves build files, recipes, compositions, machine configurations, services,
  deployment policies, pipelines, system test scenarios and possibly orchestration
  (HOMELAB-ADR-0005). It knows none of them: each host extends it.
- It is the homelab's own language, inspired by Clojure and free to differ where that serves its
  goals, with concise literals and libraries, macros included, written in the language itself.
- Results must be deterministic, bounded and reproducible from source bytes. Effects exist only
  where a host grants them. Building the language is also a learning goal.
- The monorepo moves as one snapshot: every file of a revision is written for that revision.

## Decision

- **Product**: `sexp-lang`, an OCaml library in `foundation/sexp-lang` that knows no host.
- **Files**: programs and data both end in `.sexp`. One reader serves both: a data file goes through
  a data profile that accepts only literal values, under limits and with located errors; it
  evaluates, expands and resolves nothing and needs no library. The consumer's contract, not the
  extension, says which profile reads a file and which forms it holds; a host never reads one file
  with both profiles. Files carry no version.
- **Reader**: hand-written, close to Clojure's: lists, vectors, maps, sets, strings, numbers,
  keywords and symbols (optionally namespaced), `nil`, `true`, `false`, `'`, `` ` ``, `~`, `~@`,
  `^`, `#(…)`, `#_` and `;`. A duplicate literal key or item is an error. Every notation not
  supported is refused with a diagnostic that names it.
- **Closeness to Clojure**: common forms, macros and functions keep Clojure's names and meaning
  where they coincide; library namespaces have the language's own names.
- **Semantics**, close to Clojure's: `nil` and `false` are false; immutable persistent collections;
  structural `=`; strict sequences; closures with arities and variadics; destructuring;
  `loop`/`recur`; strict comprehensions; namespaces (SEXP-LANG-ADR-0002); `ex-info`, `try`,
  `catch`, `finally`; metadata on definitions.
- **Analysis**: one top-level form at a time is read, expanded, resolved and evaluated before the
  next. A name is used after its definition; `declare` announces a later one.
- **Macros**: a macro is a definition marked as one. Expansion runs during analysis, with the same
  purity and limits and no capability. Generated symbols are a kind of symbol that source code
  cannot write, qualified by the namespace that expands them: unique within an evaluation,
  identical for the same source, independent of other modules. Expansions keep their call and
  definition sites and can be printed.
- **Order**: a value is orderable when it contains, at any depth, no function, capability, `NaN`
  or opaque value without a host-defined order. Only orderable values may be map keys or set items.
  Maps and sets iterate in one canonical total order; for orderable values, `=` and comparison
  agree. Expressions are evaluated in source order whatever the order of the result.
- **Numbers**: exact integers of any size; exact ratios, always reduced, an integral one being an
  integer; IEEE doubles. Mixing exact and double gives a double. `=` never equates an exact and a
  double; `==` compares exact mathematical values, never rounding an exact. Dividing an exact by
  zero is an error; `NaN` equals nothing. Each host contract states which kinds it accepts.
- **Deliberate differences**, each with its diagnostic: strict evaluation, never lazy; canonical
  order; no integer overflow; no mutable references, dynamic variables, host interop, `eval` or
  `load`; no extension registry shared between modules, hence no protocols or multimethods.
- **Purity**: evaluation has no I/O, clock, randomness, process, network or environment access.
  Effects exist only as operations on capability values that a host passes as arguments.
- **Errors and termination**: ordinary errors are values (data, category, location, chain of calls
  and expansions) that `try` catches. A host may cancel an evaluation: cancellation cannot be
  caught, but `finally` blocks run within a grace period the host sets. An exhausted limit or an
  expired grace ends the evaluation at once; it may end the process, so no cleanup of external
  resources may depend on the language.
- **Determinism**: a pure evaluation that completes yields equal results from equal sources, equal
  native interfaces and equal arguments. Completing within limits may vary with load; a limit
  failure is reported as such, never as another result. An evaluation given capabilities observes
  the world; its effects go only through those capabilities.

## Rejected alternatives

- The interpreter inside `build-lang`, or in `system/`: the core could take on the build system's concepts.
- A Clojure dialect with `clojure.*` namespaces and `.clj` files: it promises a compatibility the language does not keep.
- A version line in every file: in one snapshot it only repeats what the revision fixes.
- EDN for data files: an external specification the language does not follow (ratios, number suffixes, tagged literals), promising an interoperability no test checks.
- A distinct extension for data files: it repeats what the consumer's contract already fixes.
- Strict booleans: safer, but against the idioms and macros of the familiar dialect.
- Forward references: several passes, for what `declare` already allows.
- A global counter for generated symbols: expansions would depend on what was loaded before.
- Lazy sequences: errors and effects would escape the phase and limits that validate them.
- Atoms or module-level state: modules are shared within an evaluation, so results would depend on order.
- Protocols and multimethods now: methods added by one module change calls made by modules that never imported it.
- Running `finally` after an exhausted limit: it may be impossible, and cleanup would rest on a failing process.
- Clojure's 64-bit integers: a second integer type and a class of overflow errors.
- Starlark, Lua or Racket: an interpreter to embed and strip, or a runtime per file.
- A parser generator for the reader: a Lisp's grammar lives in special forms and macros over data.

## Consequences

- The owner maintains a reader, analyzer, macro expander, evaluator and diagnostics.
- A change to the language converts every affected file of the snapshot in the same change.
- Interpreted library code is slower than native code; analysis may later be cached by content.

## Open questions

- Regular expressions in linear time, characters, records and dispatch scoped to imports: each with
  its first consumer.

## Verification

- A refusal corpus covers each unsupported notation and deliberate difference, located.
- Equal sources evaluate to equal results, alone or after unrelated modules; expansions are identical.
- A map key or set item that is not orderable, at any depth, is refused.
- Exhausting a limit is uncatchable; a cancellation runs `finally` blocks within the grace period only.
- Without capability values, an evaluation performs no I/O, observed by tracing system calls.
