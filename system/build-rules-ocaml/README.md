# build-rules-ocaml

Translates OCaml and C glue declarations into artifact specifications and action recipes.

The backends implement the [engine's rule contract](../build-engine/docs/rules.md) for
[OCaml discovery, compilation](../build-engine/docs/rules.md#ocaml-discovery-and-compilation),
[archives, linking and tests](../build-engine/docs/rules.md#ocaml-archives-links-and-tests),
and [C glue compiled with `zig cc`](../build-engine/docs/rules.md#c-glue).

An `ocaml-binary` must choose `#:distribution 'none` or `#:distribution 'relocatable`.
The relocatable mode exports the named launcher, its ELF and the three pinned runtime files
from one target. Keep the five restored files together when moving or launching the binary.

## Build and test

Run `hlab-build build --product build` with the [required build options](../build-cli/docs/cli.md#build).
