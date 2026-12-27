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
`false-test-marker`, `kernel-only`, `kernel-only-call` and `not-a-function`. For each, the
module and the report are the files of `tests/host-parameters/NAME/`, `walk-test.sexp` and
`expected`, byte for byte those of the script. **The status expected is stated by the test
itself**, in the namespace: 0 for `pure`, `vector-arglists`, `false-test-marker` and
`kernel-only`, and 1 for the six others. Each call of the environment has 15,000 ms; the
deadline of the scenario is 60,000 ms.

| Shows | By |
|---|---|
| the status of the host | 0 when every test of the module passed, 1 otherwise |
| **its whole report** | standard output is the lines expected, a line `in …` or `expanding …` being compared without the spaces before it |
| it says nothing else | standard error is empty |

**`not-a-function` compares all but one message**, as the script did. Its report has the
line `FAIL sexp-lang.walk-test/invalid: MESSAGE at tests/modules/walk-test.sexp:3:51`: what
the language says of a call of what is no function is not specified here, so the text
between the subject and the location is replaced by `MESSAGE` before the comparison, when
there is one. The subject, the location and the line of totals are compared. **A message
that says that the test has parameters is not replaced**, and fails the test: the host must
reach the call.
