# build-rules-ocaml

Translates OCaml declarations, including their C stubs, into artifact specifications and action recipes.

The backend implements the [engine's rule contract](../build-engine/docs/rules.md) for
[OCaml discovery, compilation](../build-engine/docs/rules.md#ocaml-discovery-and-compilation),
[archives, linking and tests](../build-engine/docs/rules.md#ocaml-archives-links-and-tests),
and [C stubs compiled with `zig cc`](../build-engine/docs/rules.md#ocaml-c-stubs).
All of these use the `ocaml` toolchain.

An `ocaml-binary` must choose `:distribution :none` or `:distribution :relocatable`.
The relocatable mode exports the named launcher, its ELF and the three pinned runtime files
from one target. Keep the five restored files together when moving or launching the binary.
The backend states this on the launcher's specification, as
[runtime requirements](../build-engine/docs/rules.md#runtime-requirements): the four other files
beside it, and a POSIX shell at `/bin/sh`. No declaration writes them.

## Build and test

Run `hlab-build build --product build` with the [required build options](../build-cli/docs/cli.md#build).
