# build-cli

Assembles the build product components into the `hlab-build` command.

[`src/cli.ml`](src/cli.ml) explicitly registers the generic files, Rust, OCaml and C glue
backends. See the [command reference](docs/cli.md) for commands, options and configuration.

The target `build-cli:hlab-build` is exported to its product: the [system tests of the
product](../build-systemtest/README.md#installed-evaluates) place the engine as it is built in
an environment, beside the one that its package installs. The export adds no target, no action
and no restored file: `--product build` requests every target, exported or not.

Use `toolchain-root rust RUN`, `toolchain-root ocaml RUN` or `toolchain-root c RUN` in the
[local configuration](docs/cli.md#configuration) to locate the toolchains used by the rules
in an absolute bootstrap run directory (`RUN`). Build declarations name neither the
toolchain nor its target platform. `evaluate` and `plan` do not need the checkout that supplied
the executable's sources: build files are evaluated with the language library and the build
vocabulary that the configuration names, `language-library foundation/sexp-lang` for this
repository, and `namespace-project` lines for a workspace that does not hold the vocabulary.
Planning measures the selected toolchain closures; only building executes a launcher.

## Build and test

Run `hlab-build build --product build` with the [required build options](docs/cli.md#build).

## Verification

The [cases of the command line](../build-systemtest/docs/cases.md), with the action vectors and the
boundary test with real toolchains, and the [relocatable distribution
check](../build-systemtest/README.md#distribution) are scenarios of `build-systemtest`. The [test
command](../test-cli/docs/cli.md) runs them on the `hlab-build` that it builds from the workspace;
the [handoff replay](../../bootstrap/README.md#replay-the-engine-handoff) asks for them.

Separately, on a dedicated [bootstrap](../../bootstrap/README.md) run, set `run` to its absolute
directory (`RUN`) and `work` to a private absolute directory outside the checkout and `RUN`, and use
`system/build-cli/tests/hidden-runs.sh "$run" "$work"` to check that the seed can plan using a
fixture toolchain when the rest of `RUN` is hidden. It temporarily hides every top-level entry in `RUN` except `build-engine`, which holds the seed and
its runtime. The check restores the entries on exit and keeps its evidence in `WORK`.
