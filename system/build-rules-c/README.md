# build-rules-c

Plans C ABI tests using pinned `zig cc` and the pinned C runtime.

The CLI registers this backend for [`c-test`](../build-engine/docs/build-files.md#rules-and-fields),
which uses the `c` toolchain.
It links the test against declared C headers and archives, then runs the executable in a
separate action. [OCaml C stubs](../build-engine/docs/rules.md#ocaml-c-stubs) belong to
the OCaml backend, not to this project.

Run `hlab-build build --product build` with the [required options](../build-cli/docs/cli.md#build).
The [store verifier](../../foundation/content-addressed-store/README.md#build-and-check) builds
and replays the C ABI caller.
