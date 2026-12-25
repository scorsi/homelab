# Test file corpus

`tests/test_file_test.ml` runs these cases through `Test_file.evaluate`, using the actual
`test.core` vocabulary. Expected values and diagnostics come from
[test-files.md](../../../docs/test-files.md) and its references.

- `case ID` starts a case. Each `in TEXT` adds one literal source line (with LF), including
  the namespace form. Empty lines and lines starting with `#` in the corpus are ignored.
- `scenario LABEL LINE:COLUMN FIELDS` gives one scenario in definition order. `FIELDS` is
  the canonical field map projected from the normalized record, with its environments and
  packages already ordered by the host. One or more `declaration TEXT` lines give its
  exact declaration bytes in test order, including LF. The test projects these declarations
  from the record using the documented mapping; planning supplies the actual run inputs.
- `empty` expects no scenarios.
- `error CODE SITE MESSAGE` gives a refusal. `SITE` is `LINE:COLUMN` in `test.sexp`,
  `WORKSPACE-RELATIVE-PATH@LINE:COLUMN` in a module, or `-` for no location. The runner
  compares diagnostic locations against the absolute paths of these files.
- Each `chain LABEL SITE` gives a line of the rendered diagnostic chain, in order, or
  `chain evaluating` for its last line. All text is literal, including backslashes and quotes.

The test action has only its declared run sources. Its byte-for-byte copies of the language
modules and the runner vocabulary can be checked from the repository root with:

```sh
for module in core test; do
  cmp "foundation/sexp-lang/modules/$module.sexp" \
      "system/test-engine/tests/fixtures/sexp-lang/$module.sexp" || exit
done
cmp system/test-runner/modules/scenario.sexp \
    system/test-engine/tests/fixtures/test-runner/scenario.sexp
```

Refresh a fixture with `cp` when its original changes, keeping the refusal locations for
`test.scenario` in step with its `:require` of `test.native`.

The mount check is run separately from the native test action. It is one case of
[`checks small`](../../../../test-testkit/docs/checks.md#small); give it the restored
`test-testkit:checks` and `test-testkit:tracer`, the restored test executables of
`test-engine:projects`, `test-engine:request` and `test-engine:plan`, this checkout's
`system/test-engine` and a work directory that does not exist, all absolute:

```sh
"$CHECKS" small "$TRACER" "$PROJECTS_TEST" "$REQUEST_TEST" "$PLAN_TEST" \
    "$PWD/system/test-engine" "$WORK" 'a mount under a modules directory is not looked at'
```

It bind-mounts a build file and a module directory inside a private user and mount
namespace. A host that cannot set up the mounts reports a fixture failure.
