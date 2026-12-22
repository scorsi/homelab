---
id: M0004
title: The common language and its standard library
status: closed
products: [SEXP-LANG]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002]
created: 2026-12-19
opened: 2026-12-22
closed: 2026-12-22
reference-revision:
---

# M0004 — The common language and its standard library

## Goal

`foundation/sexp-lang` provides the common language as an autonomous, usable and tested OCaml
library that knows no host, with its standard library written in the language itself. Its tests,
in OCaml and in the language, run as cached build targets. Editing a library function or macro
reruns exactly the tests that read it and recompiles nothing. A minimal second host, with a
native interface and a capability of its own, shows that the host interface is not shaped by the
build system.

The build engine keeps reading version 3 build files until M0005, which follows directly and
removes the version 3 interpreter.

## Language, product and deferrals

- **The language makes possible**: Clojure-like data and code, namespaces, macros, destructuring,
  arities and variadics, `loop`/`recur`, strict `for`, structured errors and cancellation,
  definition metadata, exact integers and ratios, doubles, a data profile for data files.
- **The product verifies**: purity and limits through expansion and loading; deterministic
  expansions; located diagnostics through calls and expansions; named differences from Clojure;
  native interfaces defined by conformance tests.
- **Still deferred**: regular expressions, characters, records, dispatch, an analysis cache, any
  host other than the test hosts (the build host comes in M0005).

## Scope

In:

- `foundation/sexp-lang` (product `sexp-lang`), OCaml: reader with code and data profiles; values,
  canonical order and numbers; analyzer for the special forms, one top-level form at a time;
  macros as marked definitions, syntax-quote and generated symbols; evaluator with closures, tail
  calls, `loop`/`recur`, `try`/`catch`/`finally`, cancellation with grace and uncatchable limits;
  namespaces and a resolver interface; native interfaces with conformance tests; opaque
  host values and capabilities with revocation; provenance; description of namespaces and
  interfaces.
- The kernel's native namespace `sexp-lang.kernel` and its conformance tests.
- The standard library as `.sexp` modules: `sexp-lang.core` (`core.sexp`, written over the kernel
  in definition order: definition macros, destructuring, binding and control macros, threading,
  `for`, sequence and collection functions), `sexp-lang.string`, `sexp-lang.set`,
  `sexp-lang.walk`, and `sexp-lang.test` (pure assertions for the library's own tests).
- Its build file (still version 3): an `ocaml-library` linking only the OCaml standard library,
  and an `ocaml-test` whose runtime sources are the library modules and the language-level tests.
- `docs/`: language reference, kernel, host interface, differences from Clojure.

Out: the build host and the conversion of build files (M0005); scenario capabilities (M0007);
product-specific vocabulary.

## Prerequisites

- SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002 and HOMELAB-ADR-0010 accepted; the revisions of
  HOMELAB-ADR-0003, HOMELAB-ADR-0004 and HOMELAB-ADR-0005 confirmed by the owner.

## Contracts to settle

Specification within the two SEXP-LANG ADRs; anything beyond them is recorded under *Divergences*.

- The special forms, the kernel's natives and the refusal table, each with its message.
- The ranks and rules of the canonical order, including nested collections and host values.
- The naming of generated symbols: qualified by the expanding namespace, unique across the forms
  and namespaces of an evaluation, distinct from user symbols.
- The bootstrap order of `sexp-lang.core`. Since no name is redefined, each macro is written once
  with its final behaviour: destructuring is defined as functions over the kernel before the
  definition and binding macros (`defn`, `let`, `fn`, `loop`) that use it.
- Doubles: `-0.0`, infinities and `NaN` in `=`, `==`, order and printing.
- The OCaml host interface: resolver, native interfaces, opaque values, capabilities, limits,
  cancellation, provenance and diagnostics.
- The data profile (which literal values it accepts) and the canonical printing of data values.

## Steps

1. Reader (both profiles), values, canonical order and numbers, with their corpus.
2. Analyzer, evaluator, errors, limits and cancellation.
3. Macros, syntax-quote, generated symbols and printable expansions.
4. Namespaces, resolver interface, visibility, native interfaces, host values and capabilities.
5. Kernel conformance tests.
6. `sexp-lang.core` in definition order, then the other library namespaces, each with tests in
   the language; kernel-only tests in namespaces stating `{:sexp-lang/core false}`.
7. Test host and second host; description, documentation and measurements.

## Acceptance criteria

1. The library and its tests build from a clean checkout with the bootstrap's engine; the library
   links nothing but the OCaml standard library.
2. Editing a function or macro of a library module reruns only the test run that reads it; the
   test executable's compilation hits. Editing an OCaml file of the core recompiles it.
3. Kernel-only tests, in namespaces stating `{:sexp-lang/core false}`, pass without
   `sexp-lang.core` and cannot use its names; a check refuses any definition of `sexp-lang.core`
   that uses a name defined after it, or redefines one.
4. Each unsupported notation and deliberate difference gives its documented message and location.
5. An error inside an expansion, a required module, or a call through two modules is reported with
   its location and the chain of calls and expansions.
6. Equal sources evaluate to equal values, alone or after unrelated modules; printing the expansion
   of a file twice gives identical bytes. Generated symbols never collide or capture a user symbol,
   across forms or across namespaces, even when macros of two namespaces expand into one form; they
   stay identical when unrelated modules are loaded before.
7. A non-orderable map key or set item, at any depth, is refused; maps built in different orders
   iterate identically; source order of evaluation is kept in literals.
8. Exhausting a limit cannot be caught; a cancellation runs `finally` blocks within the grace
   period and no further; an ordinary error is caught by `try`.
9. Under `strace -f -e trace=%file,%process,%network`, the test host reads only the sources its
   resolver returns and starts no process.
10. Requiring a missing, cyclic or hidden module, or a native namespace the host does not provide,
    is refused before evaluation.
11. The second host registers a native interface and a capability; a function given the capability
    uses it, fails after the host revokes it, and nothing obtains it otherwise.
12. Numbers follow the documented rules, including reduced ratios, exact-to-double conversion to the
    nearest double, `(= 1 1.0)` false, `(== 1 1.0)` true, `(== 9007199254740993 9007199254740992.0)`
    false, `-0.0` and `0.0` as documented, and division of an exact by zero.
13. The data profile, without `sexp-lang.core`, reads every data value of the corpus and prints it
    back in canonical form, byte-identical on a second round trip; it refuses code notations and an
    invalid last form, located, within its limits, and evaluates nothing.
14. The description of each namespace and interface matches its definitions and registration, and
    shows language code only what it could refer; the time to load `sexp-lang.core` is recorded.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The core knows no host | SEXP-LANG-ADR-0001 | Criteria 1 and 11 |
| No effect without a capability | SEXP-LANG-ADR-0001 | Criteria 9 and 11 |
| Library changes rebuild no binary | SEXP-LANG-ADR-0002 | Criterion 2 |
| Deterministic evaluation and expansion | SEXP-LANG-ADR-0001 | Criterion 6 |

## Bootstrap

Unchanged: the seed does not link `foundation/sexp-lang` yet. Its reader is hand-written and no
file is generated.

## Demonstration

Existing commands: `hlab-build build` on `sexp-lang:` targets. No new command.

## Evidence

Platform: `shosai`, NixOS 26.05, Linux 6.18.66 x86_64, pinned toolchains only. `run` is the run
directory of `bootstrap/tools/build.sh` at `main` `bc096e5`; the engine is the bootstrap's
`$run/build-engine/hlab-build`. Worktrees: `adr` `2f406cf`, `docs` `20f071f`.

### Step 1 — reader, values, canonical order and numbers (`main` `b849ce4`)

Partial evidence: it covers the step, not a whole criterion. No criterion is complete yet.

- Code that exists: `foundation/sexp-lang/src` (`Sexp_budget`, `Sexp_number`, `Sexp_value`,
  `Sexp_printer`, `Sexp_reader`) and the version 3 `build.sexp` (an `ocaml-library` with no link and
  no `#:stdlib-libraries`, three `ocaml-test` targets). No evaluator, namespace or library module.
- Tests that exist: `tests/number_test.ml`, `tests/value_test.ml`, `tests/reader_test.ml` and their
  corpora under `tests/corpus/`. Each suite and corpus was written from the specification by an
  agent that never read or ran the implementation it checks; oracles for numbers were derived
  with Node `BigInt` and re-derived with Perl `Math::BigInt`.
- Tests that ran: from `git archive b849ce4` in an empty directory, with a new store and an absent
  index, `env -i $run/build-engine/hlab-build build --config C --workspace W --store S --index I
  --scratch X --trace T --out O --product sexp-lang` exited 0 with 24 actions executed. A second
  run with a new `--out` exited 0 with 24 hits and identical restored files.
  - `sexp-lang:numbers`: 45 groups, 190,255 cases, no failure (parts of criterion 12: reduced
    ratios, nearest double, `==` without rounding an exact, division of an exact by zero).
  - `sexp-lang:values`: 9 groups, 216,050 cases, no failure (parts of criteria 7 and 12: equality,
    canonical order, non-orderable keys and items refused at any depth, maps built in different
    orders iterate identically, canonical printing).
  - `sexp-lang:reader`: 12 groups, 989 cases (803 corpus cases and 186 programmatic checks), no
    failure (reader parts of criteria 4 and 13: each refusal with its message and location, the
    data profile refusing code notations and an invalid last form, byte-identical second round
    trip, limits).
- Specification settled for the step: `foundation/sexp-lang/docs/language.md` at `b849ce4`.

### Step 2 — analyzer, evaluator, errors, limits and cancellation (`main` `465691a`)

Partial evidence: it covers the step. The evaluator runs the special forms over natives supplied
by its caller; macros, namespaces, the kernel and the library do not exist yet, so no criterion
is complete.

- Code that exists: `src/sexp_eval` (analyzer and evaluator), cancellation in `src/sexp_budget`,
  functions and error values in `src/sexp_value` and `src/sexp_printer`.
- Tests that exist: `tests/eval_test.ml` and `tests/corpus/eval/`, written from the specification
  by another model than the implementation's, without reading or running it, over test natives
  that stand in for the kernel.
- Tests that ran: from `git archive dad81e4` (the code and tests of `465691a`, before its
  documentation commit) in an empty directory, with a new store and an absent index, the same
  `hlab-build build … --product sexp-lang` command exited 0 with 30 actions executed; a second
  run with a new `--out` exited 0 with 30 hits and identical restored files.
  - `sexp-lang:eval`: 17 groups, 1,236 cases (736 corpus cases, 500 programmatic checks), no
    failure. It covers, for the evaluator alone: the analysis refusals and deliberate differences
    with message and location (part of criterion 4); error location and chain of calls (part of
    criterion 5); source-order evaluation of literals and refusal of non-orderable or duplicate
    keys after evaluation (part of criterion 7); limits that no `catch` sees and that run no
    `finally`, cancellation running `finally` blocks within the grace period and no further, and
    ordinary errors caught by `try` (criterion 8, with test natives instead of the kernel).
  - `sexp-lang:numbers`, `sexp-lang:values` and `sexp-lang:reader` ran again with the counts of
    step 1 and no failure.
- Specification settled for the step: `foundation/sexp-lang/docs/language.md` at `465691a`.

### Step 3 — macros, syntax-quote, generated symbols and printable expansions (`main` `a48d7f8`)

Partial evidence: it covers the step. Namespaces, the kernel and the library do not exist yet, so
no criterion is complete; the evaluation still has a single namespace, named by its caller.

- Code that exists: macro expansion, syntax-quote, generated symbols, the function shorthand and
  `eval_expanded` in `src/sexp_eval`.
- Tests that exist: `tests/corpus/macros/` and the macro groups of `tests/eval_test.ml`, written
  from the specification by another model than the implementation's, without reading or running it.
- Tests that ran: from `git archive a48d7f8` in an empty directory, with a new store and an absent
  index, the same `hlab-build build … --product sexp-lang` command exited 0 with 30 actions
  executed; a second run with a new `--out` exited 0 with 30 hits and identical restored files.
  - `sexp-lang:eval`: 25 groups, 1,723 cases (736 evaluator corpus cases, 380 macro corpus cases,
    607 programmatic checks), no failure. For macros it covers: expansion errors and refusals with
    their location and chain of calls and expansions (part of criterion 5); printed expansions
    byte-identical between two evaluations and unaffected by other evaluations, generated symbols
    that never equal a readable symbol nor one another across expansions (part of criterion 6,
    within one namespace); an endless expansion ending as a limit that nothing catches.
  - `sexp-lang:numbers`, `sexp-lang:values` and `sexp-lang:reader` ran again with the counts of
    step 1 and no failure.
- Specification settled for the step: `foundation/sexp-lang/docs/language.md` at `a48d7f8`.
- SEXP-LANG-ADR-0002 was revised in place by the owner's decision (`adr` `bc13b82`, reviewed at
  `45c83d4`): syntax-quote is a special form of the kernel.
- Review: a model that wrote neither the code nor the tests read `src/sexp_eval.ml` at `a48d7f8`
  and reproduced five defects, all in limits and cancellation (native stack overflow under
  thousands of nested `loop*` forms or templates; a trace built past the memory limit; a
  quadratic check that never consulted the budget; one level of depth leaked by a cancellation).
  They are fixed at `main` `ac8308e`, with 49 regression cases at `ae6dd4c` written by a third
  model from the contract; linked against the code of `a48d7f8`, 30 of them fail. From
  `git archive 2f8f5e0`, the same cold and warm builds exited 0 (30 executed, then 30 hits,
  identical files): `sexp-lang:eval` 26 groups, 1,772 cases, no failure; the three other targets
  unchanged. The same executable also passed with the OCaml stack limited to 8 MiB
  (`OCAMLRUNPARAM=l=1M`), outside the build.


### Steps 4 and 5 — modules, host interface and the kernel (`main` `2275ced`)

Partial evidence: `sexp-lang.core`, the other library namespaces and the test hosts do not exist
yet, so no criterion is complete. Interface versions were dropped by the owner (*Divergences*).

- Code that exists: `src/sexp_module` (`ns` forms, import graphs), modules, resolver, native
  interfaces, opaque values and capabilities in `src/sexp_eval` and `src/sexp_value`,
  `src/sexp_kernel` (71 natives).
- Tests that exist: `tests/module_test.ml` with `tests/corpus/modules/`, and
  `tests/kernel_test.ml` with `tests/corpus/kernel/`, each written from the specification by
  another model than the implementation's, without reading or running it.
- Tests that ran: from `git archive 94920f0` (the code and tests of `2275ced`, before its
  documentation commit) in an empty directory, with a new store and an absent index, the same
  `hlab-build build … --product sexp-lang` command exited 0 with 42 actions executed; a second
  run with a new `--out` exited 0 with 42 hits and identical restored files.
  - `sexp-lang:modules`: 14 groups, 414 cases, no failure. With an in-memory resolver and a
    stand-in kernel, it covers: a missing, cyclic or hidden module and an absent native namespace
    refused before anything is evaluated (criterion 10, without a test host); errors located
    through two modules (part of criterion 5); generated symbols across namespaces (part of
    criterion 6); a capability used, revoked and never held by a definition (criterion 11,
    without the second host); provenance of the sources read.
  - `sexp-lang:kernel`: 9 groups, 2,466 cases, no failure; each corpus case is a module stating
    `{:sexp-lang/core false}` over the real kernel. It covers the numbers of criterion 12.
  - `sexp-lang:eval`: 26 groups, 1,782 cases, no failure; `sexp-lang:numbers`,
    `sexp-lang:values` and `sexp-lang:reader` as in step 1.
- Specification settled for the steps: `foundation/sexp-lang/docs/language.md` and
  `foundation/sexp-lang/docs/kernel.md` at `2275ced`.
- Review: a model of another vendor, which wrote neither the code nor the tests, reproduced
  three gaps at `2275ced`. Two were fixed at `main` `9e0e51a` with cases at `b0610dc`
  (`macroexpand` stopped on an expansion equal to its form; `:refer` accepted a name only
  declared); the third was settled in the specification (a cyclic require is refused before
  `visible` is asked). `reduce` also gained its two-argument form. From `git archive 6980674`, a
  cold build exited 0 (42 executed): `sexp-lang:kernel` 2,525 cases, `sexp-lang:modules` 416,
  `sexp-lang:eval` 1,782, no failure; the three other targets unchanged.

### Steps 6 and 7 — standard library, test hosts, description and second host (`main` `a2fe404`)

Evidence gathered by the orchestrating agent on `shosai` (NixOS 26.05, Linux 6.18.66 x86_64), with
the engine and OCaml launcher of the bootstrap. The owner has not reviewed it.

- Code that exists: `modules/{core,test,string,set,walk}.sexp` (the library, written in the
  language; `sexp-lang.core` over the kernel alone), `src/sexp_describe`.
- Tests that exist: `tests/modules/*-test.sexp` (six namespaces, written from the specification
  by a model of another vendor than the library's author, without reading it), the test host
  `tests/lang_test.ml`, `tests/core_order_test.ml`, and the second host `tests/host_test.ml`
  (written from `sexp_describe.mli` alone).
- Criterion 1: from `git archive a2fe404` in an empty directory, with a new store and an absent
  index, `hlab-build build … --product sexp-lang` exited 0 with 61 actions executed and 15 hits;
  a second run made 76 hits and identical outputs. Fourteen test targets, no failure:
  `lang-core` 138 tests, `lang-kernel` 40, `lang-string` 18, `lang-test` 10, `lang-set` 8,
  `lang-walk` 7, `core-order` 12 checks, `host` 32 checks, `kernel` 2,525 cases, `modules` 418,
  `eval` 1,783, and `numbers`, `values`, `reader` unchanged.
- Criterion 2, in that workspace: editing the docstring of `union` in `modules/set.sexp`
  executed one action, the run of `lang-set` (75 hits); editing the docstring of the macro `when`
  in `modules/core.sexp` executed seven runs (`core-order`, `host`, `lang-core`, `lang-set`,
  `lang-string`, `lang-test`, `lang-walk`) and no compilation, `lang-kernel` hit; appending a
  comment to `src/sexp_printer.ml` executed the library's `discover` and the compilation of that
  file, and everything after it hit, its outputs being unchanged.
- Criterion 3: `lang-kernel` passes with only its own file among its run sources;
  `core-order` refuses, on in-memory sources, a `def` without a value in a source form and in an
  expansion, a name used before its definition, a second definition and the definition of a
  kernel name, and passes on `modules/core.sexp`.
- Criterion 9: `strace -f -e trace=%file,%process,%network` of the test host built from
  `a2fe404`, run in the project directory (221 tests, exit 0): one `execve`, its own; no socket;
  besides the dynamic loader's lookups, the files opened are `tests/modules`, its six test files
  and the library modules each evaluation loads.
- Criterion 11: `host` registers `host-test.journal` and a capability; 13 checks cover its use,
  its revocation (`capability NAME is revoked`, caught as `:capability`) and that neither a
  definition nor an expansion can hold it.
- Criterion 14: `host` compares the descriptions of `sexp-lang.kernel`, `host-test.journal`,
  `sexp-lang.core` and an in-memory module with the registered interfaces and
  `Sexp_eval.definitions` (18 checks). Time to load `sexp-lang.core`, median of 101 loads in
  fresh evaluations, read from the `host` run of the cold build: 4.8 ms.
- Review: a model of another vendor, which wrote none of it, reproduced defects at `d89d930`.
  Fixed with cases: an alias equal to a namespace name redirected the qualified names of
  expansions (`main` `a9bfcb5`: full names win, such an alias is refused); the
  order check missed a declaration made by a macro; `loop` bound patterns out of order; the
  threading macros kept their last step out of tail position; a `range` whose step does not
  advance; `is` on a non-orderable head; wrong kinds accepted. A native called in tail position
  now keeps its caller's frame in traces.

## Divergences

- 2026-12-22, decided by the owner: native interfaces carry no version. SEXP-LANG-ADR-0002 and
  BUILD-ADR-0001 were revised in place (`adr` `df54084`), and this entry's scope, contracts,
  step 5, criterion 10 and invariants were reduced accordingly: the interface versions, the
  signature fingerprints and the repository check are gone. A host and the library it reads come
  from one revision; an older revision is evaluated by the host built from it.
- 2026-12-22, decided by the owner: syntax-quote is a special form of the kernel, where
  SEXP-LANG-ADR-0002 said it expands to kernel operations; the ADR was revised in place (`adr`
  `bc13b82`).
- 2026-12-22, decided by the owner: a namespace starts with its product's name and lives under
  `modules/` (`sexp-lang.core` is `modules/core.sexp`), where HOMELAB-ADR-0003 said the project's
  name and directory; the ADR was revised in place. Step 6 had first placed the library under
  `lib/sexp-lang/`, which followed neither.
- 2026-12-22, decided by the owner: `sexp-lang.string` names its reversal `reverse-string` and
  has no `index-of`, since a module never defines a name it refers implicitly.
- 2026-12-22, accepted by the owner: the kernel differs from Clojure in that strings are not
  sequences, natives refuse wrong kinds with `:type` errors, `error` builds an error of a chosen
  category, and there is no `reduced`.

## Known limitations

- Two interpreters coexist until M0005: version 3 for build files, the new language for its tests.
- Library code is interpreted on each evaluation; no analysis cache yet.
- `find` and `select-keys` return the key as given, not the one stored; `distinct`, `frequencies`
  and `group-by` need orderable items; several library functions name the underlying native in
  their `:type` errors.
- `sexp-lang.walk` and wide macro forms use depth in proportion to nesting or operand count;
  `sexp-lang.string/split` and the kernel's `index-of` are quadratic on long repeated prefixes.
- Near the memory limit the budget forces a full collection at each check, which slows large
  constructions.

## Unblocks

Build files in the common language (M0005), and every later host.

## Review
