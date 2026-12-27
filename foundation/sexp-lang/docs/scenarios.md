# The scenarios of the language

`foundation/sexp-lang/test.sexp`: one scenario, `host-parameters`, which takes the place of
`tests/lang-host-parameters.sh`.

**It is written**, and of the gate. A test file is a file of the test system wherever it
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

## What this scenario does not judge: the language itself

<a id="the-bar"></a>**The scenarios of a workspace are not the bar for the language that their
runner is written in.** The runner of a request is built from the workspace of the request,
and it evaluates every test with the library of that workspace: a mistake of `src/` is in
the runner too.

- A mistake that makes a failure pass blinds every scenario, those of the other projects
  included. It was shown: with an `apply` that swallows the errors of what it calls, this
  scenario passes, and still passes when each of its ten statuses is replaced by one that
  no host gives.
- A mistake that breaks the runner fails the request before any assertion is reached. The
  request is red, and says nothing of what the cases would have seen.

So there are two bars, and each mistake has one:

| What is tested | Its bar | In the gate |
|---|---|---|
| **the language**: `src/`, and `modules/` | **the native test targets of this project**, the tests of a library from inside: `numbers`, `values`, `reader`, `eval`, `modules`, `kernel`, `core-order`, `lang-kernel`, `lang-core`, `lang-test`, `lang-string`, `lang-set`, `lang-walk`, `host` | built and run [before any scenario is asked for](../../../system/test-cli/docs/verification.md#what-comes-before-the-scenarios); one that fails stops the gate there |
| **the host of the library's tests**, `tests/lang_test.ml`: what it does with the parameters of a test | this scenario | with the other scenarios |

- **A mistake of the language that no native target fails is a case that those targets
  lack**, whatever a scenario does with it. One is known: a definition whose `:arglists` has
  one parameter vector and lost it passed the fourteen targets. The case is of
  `tests/eval_test.ml`, the target `eval`: what `Sexp_eval.definition` gives of such a
  definition holds its `:arglists` whole, `([])`, `([x])` and `([x y])`. It could not be a
  case of the corpus, whose `meta` reads the metadata of a value, not of the entry of a
  definition, which is where the mistake was.
- These native tests are no second form of the script that this scenario replaces. They
  were there before it, they test the library and not its host of tests, and they are the
  ground that every scenario stands on: here the test product would be judging itself.
  **The owner accepted this reading on 2026-12-27**: it is the third exception of his rule
  that a test in shell becomes a scenario.
- **`tests/lang-host-parameters.sh` leaves when both hold**: the gate runs the fourteen
  targets before its scenarios; and each mistake of the list that is in `src/` fails one of
  them, the others failing an assertion of this scenario and not a runner that broke.
