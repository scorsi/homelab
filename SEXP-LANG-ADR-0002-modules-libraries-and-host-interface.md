---
id: SEXP-LANG-ADR-0002
title: Common language — modules, standard library and host interface
status: accepted
importance: architectural
owner: SEXP-LANG
created: 2026-12-19
accepted: 2026-12-22
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, BUILD-ADR-0001, BUILD-ADR-0002]
---

# SEXP-LANG-ADR-0002 — Common language: modules, standard library and host interface

## Context

- Libraries, conventions and macros must change without rebuilding OCaml binaries, as long as the
  native interfaces they use keep their contract; native code should be as small as reasonable.
- An edit to a library must change only the results that depend on it, and every host must know
  which source bytes an evaluation read.
- Hosts (the build engine, test runners, future tools) provide different native operations and
  capabilities. A host and the library it reads come from one revision of the repository.
- Identity is logical, and consumed contracts carry an explicit visibility (HOMELAB-ADR-0003).

## Decision

- **Namespaces**: a module is a namespace declared by a literal `ns` form, the first form of its
  file, with Clojure's shape. `:require` binds an explicit alias; `:refer` lists names explicitly.
  There is no wildcard refer, computed require, search path or environment lookup; imports form an
  acyclic graph.
- **Resolution**: the host maps a namespace name to source bytes and export metadata through a
  resolver; the core never sees a file layout. One instance of a module is shared within an
  evaluation, which purity makes safe.
- **No registration**: loading a namespace only defines its names. The language has no operation
  that registers anything with a host; hosts read definitions and their metadata after evaluation.
- **Visibility**: a module's attribute map may state who may require it, and the host's resolver
  gives it meaning; a definition may be private to its module.
- **Kernel and standard library**: the kernel holds the special forms and a native namespace
  `sexp-lang.kernel` (values, equality, ordering, arithmetic, strings, `reduce`, `sort`, errors,
  metadata, macro expansion). `sexp-lang.core` is written in the language over the kernel alone,
  each definition after those it uses and none redefined; syntax-quote is a special form of the
  kernel and uses no name of `sexp-lang.core`. Every other namespace refers the kernel and
  `sexp-lang.core` implicitly, unless
  its attribute map states `{:sexp-lang/core false}`: it then refers the kernel alone, as
  `sexp-lang.core` itself does. Other library namespaces are required explicitly.
  `sexp-lang.core` may later be split into internal namespaces without changing what other
  namespaces refer.
- **Location**: the library lives as modules of `foundation/sexp-lang`, read from source; the host's
  configuration names where. No library code is embedded in a binary.
- **Native interfaces**: the kernel and each host's native namespaces form interfaces, without
  versions. Conformance tests define the behaviour of each interface and run against its
  implementation. A namespace requires a host's native namespace as it requires any other.
- **Host values**: a host may define opaque values with a type, printing, equality and optionally
  an order, such as patterns or capabilities.
- **Capabilities**: only hosts create them, never language code or macro expansion. They cannot be
  serialized or rebuilt from text. A host may revoke one at any time and revokes it when its
  resource ends; using a revoked capability is an error. A namespace obtains one only as an
  argument, so a loaded module never holds one.
- **Provenance**: an evaluation reports to its host every source it read, with its bytes.
- **Description**: the core describes every loaded namespace (public names, arities, metadata,
  macros) and every native interface, from the implementation. Language code sees through it only
  what it could refer.

## Rejected alternatives

- Library code embedded in binaries: every edit rebuilds hosts and reruns what uses them.
- A separate standard-library project: its macros depend on the exact special forms and kernel.
- Most of the library in OCaml: each change would need a rebuild.
- Paths in `require`, implicit search paths or `:refer :all`: undeclared or shadowed names change results.
- A registration context while loading: declarations would depend on load order and on library code.
- Versioned native interfaces with fingerprints: bookkeeping for a mismatch that one revision never produces; an older revision is evaluated by the host built from it.
- Effectful natives filtered per host: a module reaches whatever a host forgot to remove.

## Consequences

- Each host supplies a resolver, its native interfaces with their conformance tests, and the module
  roots it resolves namespaces under (HOMELAB-ADR-0003).
- Library namespaces are interpreted; hot paths may move into the kernel, checked against the library definition they replace.
- Conformance tests bound behavioural compatibility; a finite suite cannot prove it.

## Verification

- Edit a library function: no OCaml target is rebuilt, and only results that depend on it change.
- Require a missing, cyclic or hidden module, or a native namespace the host does not provide: a
  refusal before evaluation.
- Using a revoked capability is an error; no macro expansion and no loaded module holds a capability.
- A test host built only on the core evaluates the standard library's own tests.
- A namespace stating `{:sexp-lang/core false}` cannot use a name of `sexp-lang.core`.
