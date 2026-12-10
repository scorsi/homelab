---
id: SEKKEIZU-ADR-0005
title: Languages, toolchains and cross-language interfaces
status: accepted
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted: 2026-12-10
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0006]
---

# SEKKEIZU-ADR-0005 — Languages, toolchains and cross-language interfaces

## Context

Sekkeizu is polyglot by responsibility, but every language costs a toolchain to pin, build rules, a
way to import its third-party packages and interoperability tests with the others. That cost is paid
by the first project, so a language is admitted only for a place no other admitted language holds
well. The bootstrap must need as few toolchains as possible. Rust is slow to build and heavy on disk.
Some nodes are small (a VPS, a router), and media clients need rich, streaming web interfaces.

## Decision

- **Admitted languages**, chosen by the execution model a project needs:
  - **Zig**, no runtime: the bootstrap path, `foundation` and `system` (primitives, storage, build
    execution, sandboxing, generations, local stores), lightweight system agents, native desktop
    applications. Owner of the C ABI.
  - **Racket**, languages: Dandori's build language, package recipes, configuration and test scenarios,
    and their evaluators (Dandori, Tsutsumi). Racket evaluates; nothing a host needs at boot or
    during recovery runs on it.
  - **Go**, I/O-bound network services whose needs its standard library covers (TLS servers,
    X.509, ACME, HTTP, DNS), and components that run on nodes without staying resident.
  - **Rust**, leaves that need memory safety without a GC, or protocol and cryptographic libraries
    that Zig lacks (Noise, TLS client certificates): daemons resident on constrained nodes,
    services parsing untrusted input, data engines on modest hardware, heavy compute workers.
  - **Elixir**, stateful and event-driven cores: workflows, supervision and reconciliation, such
    as media application cores, the cluster controller and scheduler, the forge server. Never chosen
    for distributed consensus because OTP eases supervision, never for heavy compute, and Erlang
    distribution never crosses a trust boundary.
  - **TypeScript with SvelteKit**: every web frontend, static sites included (prerendered). A
    frontend may render on the server. Its server is the product's interface layer: it holds
    sessions and calls the backends through clients generated from their protobuf schemas, and it
    owns no business state. Each frontend closes its list of npm packages in its ADR.
- **Each project argues its language** in its ADR against these criteria. A language outside this
  list needs a new ADR.
- **Rust stays a leaf**: never in the bootstrap path, and no `foundation` or `system` target depends
  on a Rust target. Each Rust project closes its list of crates in its ADR.
- **Platform-imposed code** (JavaScript in a browser, a device's plugin language, a mobile OS shell)
  uses the language the platform imposes, confined to the code that runs there. It is not a
  repository language.
- **Toolchains**:
  - Pinned official archives, verified by checksum, and by signature where the project publishes one.
  - `zig cc` is the only C toolchain.
  - Upgrades are explicit.
  - A rule declares the toolchain it needs; the configuration provides the implementation. No version
    appears in a build file. The current pins are recorded in the toolchain configuration.
  - Third-party packages from language registries are pinned and verified. A build never resolves
    against a registry.
- **In-process interface**: a C ABI, statically linked first. A hand-maintained C header is the
  contract. Handles are opaque, integer widths explicit, buffers passed as pointer and length, and
  memory freed by whoever allocated it. Native code inside the BEAM (a NIF) is an exception argued
  in the project's ADR.
- **Between processes**: protobuf, length-prefixed and size-bounded, over Unix sockets on a host;
  across hosts, the transport is chosen by the product's ADR. A language pair is relied on only after
  an interoperability test passes in both directions, covering unknown fields and schema versions N
  and N+1. Protobuf bytes are never hashed as content identity.

## Rejected alternatives

- Nim for CLIs and the upper layer: it overlaps Zig and Go and adds a toolchain to the bootstrap.
- Starlark and Nix for builds and recipes: two interpreters and two descriptions of each project,
  where one Racket `#lang` per language covers both.
- Lua for scripting and extensions: configuration is evaluated by Racket; extensions go through IPC.
- Rust above `system` by default: build times and dependency trees grow with every project.
- Zig for every resident agent: no TLS client certificates and no Noise library in its standard
  library, so protocol code would have to be written by hand.
- Go for every networked component: its runtime floor is paid permanently on every small node.
- Server-rendered templates or LiveView for interfaces: unsuited to rich clients such as media
  players.
- Rust compiled to WebAssembly (Leptos, Dioxus): media APIs are JavaScript, the code compiles twice,
  and a WebAssembly toolchain must be pinned.
- Astro next to SvelteKit: two frameworks for the same output.
- Client-side-only frontends: tokens in the browser, CORS and one round trip per backend, where
  server rendering keeps sessions and aggregation on the server.

## Consequences

- Six toolchains to pin, two of them in the bootstrap path (Zig and Racket).
- The JavaScript toolchain is the hardest to make hermetic: npm packages ship native binaries.
- Server-rendered frontends run a pinned JavaScript runtime in production, with their npm packages.
- Zig and Racket lack mature protobuf codecs; each needs one before relying on a pair.
- Upgrading a pre-1.0 toolchain such as Zig costs maintenance at each release.

## Open questions

- Dandori in Racket, for its first milestone: a compiled executable that reads build files
  itself (never compiled files found beside them) and evaluates them in a restricted `#lang` that
  rejects `require`, I/O, the clock, `#reader` and other languages. Still to settle: a time and
  memory bound per evaluation, a cache of compiled build files keyed by content, and the interface
  with Kumiki (Racket FFI or protobuf).
- How native manifests (`Cargo.toml`, `go.mod`, `mix.exs`, `package.json`) and third-party lockfiles
  relate to build files: settled when the first language with third-party dependencies enters the build.
  Bazel, Buck2 and Pants let the native tool resolve versions, then import that resolution one way.

## Verification

- The bootstrap needs only the pinned archives.
- An ABI test suite runs on Linux.
- No build file contains a toolchain version.
- Dandori rejects a `foundation` or `system` target that depends on a Rust target.
- Each project's ADR names its language and the criterion it meets; review checks it.
