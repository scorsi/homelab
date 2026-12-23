# package-cli

Assembles the package product's library into the `hlab-package` command.

[`src/`](src/) holds the command line: its arguments, the configuration of the package host and
the diagnostics. Everything that the commands do, the
[package manager](../package-manager/README.md) does. See the
[command reference](docs/cli.md) for the commands `candidate` and `install`, the configuration,
diagnostics and exit statuses.

`hlab-package` contains no build engine and no rule backend. To [prepare a
candidate](../package-manager/docs/candidates.md) it runs `hlab-build`, named explicitly, as a
process: the engine checks the referenced targets on behalf of the package file's project,
builds what is missing and writes an
[artifact report](../build-engine/docs/formats.md#artifact-report). To install, it reads a
[content-addressed store](../../foundation/content-addressed-store/README.md) and nothing else.

## Targets

| Target | Rule | Provides |
|---|---|---|
| `hlab-package` | `ocaml-binary`, `:distribution :relocatable` | The executable and its four sibling runtime files. Not exported. |

It links `sexp-lang:library`, `content-addressed-store:ocaml-binding`,
`package-manager:library` and `content-addressed-store:archive`, with the C linker flags that a
Rust static archive needs.

## Build and test

Run `hlab-build build --product package` with the
[required build options](../build-cli/docs/cli.md#build). The product's unit tests are
[those of the library](../package-manager/README.md#tests).
