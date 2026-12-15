# build-rules-ocaml

Translates OCaml and C glue declarations into artifact specifications and action recipes.

The backends implement the [engine's rule contract](../build-engine/docs/rules.md) for
[OCaml discovery, compilation](../build-engine/docs/rules.md#ocaml-discovery-and-compilation),
[archives, linking and tests](../build-engine/docs/rules.md#ocaml-archives-links-and-tests),
and [C glue compiled with `zig cc`](../build-engine/docs/rules.md#c-glue).
