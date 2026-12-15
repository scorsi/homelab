# build-cli

Assembles the build product components into the `hlab-build` command.

[`src/cli.ml`](src/cli.ml) explicitly registers the generic files, Rust, OCaml and C glue
backends. See the [command reference](docs/cli.md) for commands, options and configuration.

Use `toolchain-root rust RUN` or `toolchain-root ocaml RUN` in the
[local configuration](docs/cli.md#configuration) to select a toolchain from an absolute
bootstrap run directory (`RUN`). `evaluate` and `plan` do not need the checkout that supplied
the executable's sources. Planning measures the selected toolchain closures; only building
executes a launcher.

## Build and test

Run `hlab-build build --product build` with the [required build options](docs/cli.md#build).

## Verification

Use the [bootstrap](../../bootstrap/README.md) to build `hlab-build`. Set `run` to the absolute
bootstrap run directory (`RUN`), `store_tool` to the absolute path to the
[store's test tool](../../foundation/content-addressed-store/README.md#build-and-check) and
`work` to a private absolute directory outside the checkout and `RUN`. From the checkout root:

```sh
engine=$run/build-engine/hlab-build
system/build-cli/tests/acceptance/run.sh "$engine" "$run/rust/run.sh" "$run" "$store_tool" "$work"
system/build-cli/tests/hidden-runs.sh "$run" "$work"
```

The [acceptance suite](tests/acceptance/) uses Perl to inspect index entries and archives the
checkout's committed `HEAD`. Its `distribution` case also needs `mount` and `unshare -Urm`
to verify relocation in a private mount namespace. Use a dedicated bootstrap run for
`hidden-runs.sh`: it temporarily hides every top-level entry in `RUN` except `build-engine`,
which holds the executable and its runtime. The plan uses a separate fixture toolchain. The
check restores the entries on exit and
keeps its evidence in `WORK`.
