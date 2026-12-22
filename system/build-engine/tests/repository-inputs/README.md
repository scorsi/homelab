# Build host repository inputs

These are byte-for-byte copies of the version 3 build files, fixtures and common-language
modules that `build-engine:host` reads from other packages. Test run sources are confined to
the target's package, so the build action mounts these copies alongside the live
`system/build-engine` inputs.

`system/build-cli/tests/verify.sh` runs the restored `build-engine:host` executable with
`--repository` on the checkout being verified. This runs the tests with the live inputs
and fails if any copy differs from its original.

To refresh a copy, take the file at the same path relative to the repository root and copy it
here without editing its contents. A package's `build.sexp` is stored as `build.sexp.in` so
discovery does not treat the copy as a package; fixtures already ending in `.in` keep their
names. If a declaration changed, update the corresponding conversion under `tests/converted/`
as well. Rebuild `build-engine:host` and run the live-checkout test again.
