# Build engine test inputs from other projects

These are byte-for-byte copies of the common-language modules that the tests of
`system/build-engine` read from other projects: the language library of `foundation/sexp-lang`
and the build vocabulary of the three `system/build-rules-*` projects. Test run sources are
confined to the target's package, so the actions of `build-engine:host` and
`build-engine:boundary` mount these copies alongside the live `system/build-engine` inputs and
make external projects of them.

The scenario [`build-systemtest:boundary-real`](../../../build-systemtest/docs/cases.md#boundary-real)
runs the restored `build-engine:host` executable with `--repository` on the workspace being
verified. This runs the tests with the live modules and fails if any copy differs from its original.

To refresh a copy, take the file at the same path relative to the repository root and copy it
here without editing its contents, and ask for that scenario again.
