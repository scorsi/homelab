# The scenarios of the language

`foundation/sexp-lang/test.sexp`: one scenario, `host-parameters`, which takes the place of
`tests/lang-host-parameters.sh`.

**It is specified and not written.** A test file is a file of the test system wherever it
lies (HOMELAB-ADR-0010): the scenario names the runner and the box, which are of `system/`.

## `host-parameters`

What the host of the library's tests, `lang-walk`, does with a test that has parameters,
with one that has none, and with what is no test. One environment, `host`:

| At | Content | From |
|---|---|---|
| `walk/` | the test executable of the host, `test` | `sexp-lang:lang-walk`, a target of this project, which states `:executable :restorable` for it: it was `:internal`, and exported its two streams alone |
| `box/` | the box | `test-testkit:box` |
| `repo/` | the workspace of the request | `:request :workspace` |

**The script built the target once for each case, through the engine**, with one module of
the workspace replaced. The scenario starts the executable that the engine built for it, in
a directory that has what its run is given: `modules/core.sexp`, `modules/test.sexp` and
`modules/walk.sexp`, copied from `repo/foundation/sexp-lang/modules/`, and
`tests/modules/walk-test.sexp`, the module of the case. A command is an argument vector.

Ten tests, one for each case of the script, with its name: `pure`, `parameters`,
`one-parameter`, `first-arglist`, `vector-arglists`, `vector-arglists-call`,
`false-test-marker`, `kernel-only`, `kernel-only-call` and `not-a-function`. For
each, the module and the report are those of the script, which is the reference until it is
removed, and then the files of `tests/host-parameters/NAME/`.

| Shows | By |
|---|---|
| the status of the host | 0 when every test of the module passed, 1 otherwise |
| **its whole report** | standard output is the lines expected, a line `in …` or `expanding …` being compared without the spaces before it |
| it says nothing else | standard error is empty |
