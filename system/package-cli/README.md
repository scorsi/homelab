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
| `hlab-package` | `ocaml-binary`, `:distribution :relocatable` | The executable and its four sibling runtime files. Exported to the `package` product. |

It links `sexp-lang:library`, `content-addressed-store:ocaml-binding`,
`package-manager:library` and `content-addressed-store:archive`, with the C linker flags that a
Rust static archive needs.

## Package

[`package.sexp`](package.sexp) declares the package `package-cli:hlab-package`, which requires
`build-cli:hlab-build`: preparing a candidate runs `hlab-build`. A root that holds both has the
five files of `hlab-build` at its root and those of `hlab-package` in the directory
`hlab-package/`, for the reason that the file gives. The command `candidate` is still told which
`hlab-build` to run: installing the two together implies no path.

## Build and test

Run `hlab-build build --product package` with the
[required build options](../build-cli/docs/cli.md#build). The product's unit tests are
[those of the library](../package-manager/README.md#tests).

## Verification

The [shell acceptance suite](tests/acceptance/) checks the repository's real candidates and
installations, the installed tools with their original inputs masked, and the syscall fault
matrix. It also checks the store and private directory after refusing a long platform token,
a macro evaluation error or a flat layout collision. The
[package scenarios](../package-systemtest/docs/cases.md#removed-shell-checks) cover the other checks.
To run the shell suite, use restored executables, the
absolute bootstrap run directory (`RUN`), the store's test tool and a private directory (`WORK`)
outside the checkout and `RUN`, from the checkout root:

```sh
system/package-cli/tests/acceptance/run.sh "$hlab_build" "$hlab_package" "$run" "$cas_test_tool" "$work"
```

Build the store's test tool as `content-addressed-store-testkit:tool`. The suite archives the
checkout's committed `HEAD` and uses Perl, user and mount namespaces (`unshare -Urm`) and, for
its system call fault matrix, `strace`; `--skip-injections` omits that matrix. The
[handoff replay](../../bootstrap/README.md#replay-the-engine-handoff) runs the remaining shell
suite with the matrix, then requests the package scenarios in the gate.
