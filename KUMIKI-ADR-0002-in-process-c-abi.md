---
id: KUMIKI-ADR-0002
title: Call Kumiki in process through its C ABI
status: accepted
importance: architectural
owner: KUMIKI
created: 2026-12-10
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [KUMIKI-ADR-0001, SEKKEIZU-ADR-0005, SEKKEIZU-ADR-0006]
---

# KUMIKI-ADR-0002 — Call Kumiki in process through its C ABI

## Context

- Kumiki executes actions on behalf of its caller. Dandori, written in Racket, needs the output
  references or the error while building the requested targets.
- The caller and executor need neither independent lifetimes nor a trust boundary between them.
  Starting an executor service must not be a prerequisite for a local build.

## Decision

- Kumiki owns the native library and its hand-maintained C header. Dandori calls that ABI in its
  own process using Racket FFI. The FFI belongs to Dandori itself, not to the build language.
- Apply the in-process contract of SEKKEIZU-ADR-0005, including its static-linking preference,
  opaque handles, explicit integer widths, sized buffers and release by the allocating side.
- Expose the execution outcome to the caller: success with output references, or an error it can
  report. A compiler or test exiting unsuccessfully must not terminate Dandori.

## Rejected alternatives

- Protobuf over a Unix socket: it isolates an executor crash, but adds a process, protocol and lifecycle.
- A CLI exchanging terminal output: presentation would become the machine interface for results and errors.

## Consequences

- A native crash in Kumiki can take down Dandori. An ordinary failure of a tool it invokes cannot
  be treated as such a crash.
- A command that uses the library needs compatible native code at build or load time; resolving
  it from a developer's host installation would break bootstrap.

## Verification

- From a clean workspace, run the compiled Dandori against the bootstrap-built Kumiki without an
  installed system copy or a listening executor process.
- Exercise the boundary from Racket: receive a real output reference, then an execution error, then
  complete another successful call in the same process.
- Check the binding against the public header, including ownership and release on error paths.
