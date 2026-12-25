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

Use the [bootstrap](../../bootstrap/README.md) to build the first `hlab-build`. Set `run` to the
absolute bootstrap run directory (`RUN`) and `work` to a private absolute directory outside
the checkout and `RUN`. From the checkout root:

```sh
system/build-cli/tests/verify.sh "$run/build-engine/hlab-build" "$run" "$work"
```

The verifier builds `--product build` and `content-addressed-store-testkit:tool` with a fresh store
and index, then replays the restored boundary test with real toolchains and runs the full
[acceptance suite](tests/acceptance/) against the rebuilt engine and restored `cas-test-tool`.
Acceptance uses Perl to inspect index entries, archives the checkout's committed `HEAD` and
retains its own compiler, counters and known-answer oracles. It has no `distribution` case:
the relocation of a distribution is a [scenario](../build-systemtest/README.md#distribution),
and the files of one are checked by the [handoff
replay](../../bootstrap/README.md#the-relocatable-distributions). Its `read-only-toolchains`
case needs `mount` and `unshare -Urm`.

Separately, on a dedicated bootstrap run, use `system/build-cli/tests/hidden-runs.sh "$run" "$work"`
to check that the seed can plan using a fixture toolchain when the rest of `RUN` is hidden. It
temporarily hides every top-level entry in `RUN` except `build-engine`, which holds the seed and
its runtime. The check restores the entries on exit and keeps its evidence in `WORK`.
