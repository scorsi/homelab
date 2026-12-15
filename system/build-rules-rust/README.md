# build-rules-rust

Translates Rust build declarations into artifact specifications and action recipes.

The backend implements the [engine's rule contract](../build-engine/docs/rules.md) for Rust
libraries, binaries and tests using the `rust` toolchain. The engine executes the resulting
[Rust operations](../build-engine/docs/execution.md#rust-operations).

## Build and test

Run `hlab-build build --product build` with the [required build options](../build-cli/docs/cli.md#build).
