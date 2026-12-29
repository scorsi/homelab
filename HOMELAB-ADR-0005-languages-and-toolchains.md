---
id: HOMELAB-ADR-0005
title: Languages, toolchains and cross-language interfaces
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0009, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0003, HOMELAB-ADR-0011]
---

# HOMELAB-ADR-0005 — Languages, toolchains and cross-language interfaces

## Context

- Every language costs a toolchain to pin, build rules, a way to import its third-party packages
  and interoperability tests, so the owner wants as few as possible. The seed must need as
  few toolchains as possible.
- Storage code parses untrusted bytes and must be memory-safe. Build and system tooling is mostly
  interpreters and graphs, and must build quickly into small distributions. Media clients need
  rich, streaming web interfaces.
- A component meant for consumers in several languages must not impose a garbage-collected
  runtime on them. A library consumed only by OCaml programs imposes nothing new.
- Build files, recipes, machine configurations, services, deployment policies, pipelines and system
  test scenarios all need composition, reuse and bounded, deterministic evaluation, and should not
  each grow their own format.

## Decision

- **Admitted languages**:
  - **Rust**: foundation libraries meant for consumers in several languages (storage first), and
    code that needs memory safety without a GC: resident daemons on constrained nodes, parsers of
    untrusted input, protocol and cryptographic libraries, device emulation. A Rust library with
    non-Rust consumers owns their C ABI.
  - **OCaml**: build and system tooling (the build engine, the package manager, test runners and
    other tools of `system/` that need not be resident), and libraries in any layer whose consumers
    are OCaml programs only, such as the common language's interpreter.
  - **TypeScript with SvelteKit**: every web frontend, static sites included (prerendered). Its
    server is the product's interface layer: it holds sessions, calls the backends through clients
    generated from their protobuf schemas, and owns no business state. Each frontend closes its
    list of npm packages in its ADR.
  - **C**, only as glue: OCaml stubs that bind a C ABI, and the tests of a C ABI.
  - **The common language** (SEXP-LANG-ADR-0001): declarations, recipes, compositions, configurations,
    policies and system test scenarios. It is interpreted by OCaml hosts and needs no toolchain.
- **Tests**: the test product runs every test (HOMELAB-ADR-0011), and asks the build engine for
  what it tests. System scenarios are written in the common language, or as OCaml programs when a
  product's ADR argues for static typing. A test native to a language stays in it: the build
  engine compiles its executable (BUILD-ADR-0003), and the test product runs it.
- **Each project argues its language** in its ADR against these criteria. A language outside this
  list needs a new ADR. Each project closes its list of third-party packages in its ADR.
- **Platform-imposed code** (JavaScript in a browser, a device's plugin language) uses the language
  the platform imposes, confined to the code that runs there. It is not a repository language.
- **Toolchains**:
  - Pinned official archives, verified by checksum, and by signature where the project publishes
    one. The package system owns the pins, and installs the toolchains (HOMELAB-ADR-0011).
  - `zig cc` is the only C compiler and the only linker driver, for C, Rust and OCaml; `zig ar` is
    the only archiver.
  - Upgrades are explicit. No version appears in a build file: a rule names the toolchain it needs,
    the configuration provides it.
  - Third-party packages from language registries are pinned and verified. A build never resolves
    against a registry; native manifests follow HOMELAB-ADR-0009.
- **In-process interface**: a C ABI, statically linked, behind a hand-maintained C header owned by
  the provider. Handles are opaque, integer widths explicit, buffers passed as pointer and length,
  memory freed by whoever allocated it. A garbage-collected language calls into Rust; Rust never
  calls into a garbage-collected runtime.
- **Between processes**: protobuf, length-prefixed and size-bounded, over Unix sockets on a host;
  across hosts, the transport is chosen by the product's ADR. A language pair is relied on only
  after an interoperability test passes in both directions, covering unknown fields and schema
  versions N and N+1. Protobuf bytes are never hashed as content identity.

## Rejected alternatives

- An OCaml library with consumers in other languages: each would embed the OCaml runtime and GC.
- Forbidding OCaml in `foundation/`: it also excludes libraries that only OCaml programs consume.
- One format per concern (build, recipes, tests, machines): each grows its own evaluator and diverges.
- An embedded general-purpose scripting language: ambient I/O to strip, and its own module system.
- Zig for general code: pre-1.0, each release breaks code, and it offers no memory safety.
- Rust for build tooling: slow builds and heavy disk use, for code that needs no manual memory control.
- C or C++ for new code: no memory safety.
- Server-rendered templates or LiveView for interfaces: unsuited to rich clients such as media players.
- Rust compiled to WebAssembly for frontends: media APIs are JavaScript, the code compiles twice.
- Client-side-only frontends: tokens in the browser and one round trip per backend.

## Consequences

- The seed needs three toolchains: Rust, OCaml and `zig`.
- A Rust static library embeds Rust's standard library; each one is several megabytes.
- The JavaScript toolchain is the hardest to make hermetic: npm packages ship native binaries.
- Protobuf codecs must be chosen and pinned for each language before relying on a pair.
- The common language is maintained in-house: syntax, semantics, diagnostics and libraries.

## Open questions

- Zig for static, libc-free executables that run before or outside a userland (relocatable
  launcher, stage-one init, guest agent): decided by the ADR of the first such component.
- Go for I/O-bound network services, and Elixir for stateful supervision cores: decided with the
  first project that needs them.

## Verification

- The seed needs only the pinned archives.
- Each C ABI has a test suite on Linux, including a C caller.
- No build file contains a toolchain version.
- Each project's ADR names its language and the criterion it meets; review checks it.
- No component with non-OCaml consumers links the OCaml runtime.
