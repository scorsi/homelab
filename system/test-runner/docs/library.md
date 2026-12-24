# The `test.*` namespaces

What a scenario namespace requires to reach its environments (TEST-ADR-0002, "Tests"). The
library is written in the common language over [`test.native`](native-interface.md) alone and
adds only what rests on it: `deftest`, `is` and `testing` are those of
[`sexp-lang.test`](../../../foundation/sexp-lang/docs/library.md#sexp-langtest), which a scenario
requires beside it.

| Namespace | File | Visibility | Provides |
|---|---|---|---|
| `test.native` | none: it is [native](native-interface.md) | | the operations |
| `test.scenario` | `modules/scenario.sexp` | `{:export :public}` | the operations under their names, steps and three helpers |

There is one library namespace. It requires `test.native` and `sexp-lang.test`, and nothing
else.

```
(ns build.acceptance.distribution
  (:require [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(deftest relocated [bundle log]
  (t/with-environment [e bundle {} 10000]
    (step log "runs where it is moved"
      (let [r (t/succeeded (t/run e (merge t/plain-fields {:arguments ["bin/witness" "two words"]})
                                  10000))]
        (is (= "argv0: bin/witness\n" (get r :stdout)))))))
```

The parameters `bundle` and `log` are what the test needs from the runner: the environment
`bundle` of its scenario, and the log.

## `test.scenario`

| Name | Argument lists | Returns |
|---|---|---|
| `start` | `[environment directories timeout]` | The environment started, with each directory of the map directories copied at its path. |
| `end` | `[started timeout]` | nil, once the started environment is ended. |
| `run` | `[started command timeout]` | The map of how the command ended in the started environment: :exit, :signal, :stdout, :stderr, :stdout-bytes, :stderr-bytes. |
| `read-file` | `[started path timeout]` | The content of the file at path, as a string. |
| `read-bytes` | `[started path timeout]` | The content of the file at path, in lowercase hexadecimal. |
| `directory` | `[started path]` | The directory at path of the started environment, to pass to start. |
| `log` | `[log message]` | nil, once message is written to the report. |
| `now` | `[clock]` | The milliseconds since the run began, never beyond the soft deadline. |
| `sleep` | `[clock duration]` | nil, after duration milliseconds. |
| `step` (macro) | `[log name & body]` | The value of body, run as the step name of the report. |
| `with-environment` (macro) | `[[name environment directories timeout] & body]` | The value of body, with name bound to the environment started, which is ended afterwards. |
| `plain-fields` | | The fields of a command that has no variable, runs at the root and reads nothing: :directory, :environment, :input. |
| `succeeded` (macro) | `[result]` | result when its command exited with status 0, else a :test/failure error. |

- `start`, `end`, `run`, `read-file`, `read-bytes`, `directory`, `log`, `now` and `sleep` are
  the natives of the same names, each bound by a `def` whose metadata gives `:doc` and
  `:arglists`: a call is a call of the native, and its errors are located at the call in the
  scenario.
- `begin-step` and `end-step` are not bound: `step` is their only use.
- No argument has a default. A value that several commands share is a definition that a
  scenario merges explicitly, as `plain-fields`.

### `step`

`(step log name body…)` runs `body` as a step: it calls `begin-step`, evaluates `body` inside
`(testing name …)`, then calls `end-step` with `:returned` and gives the value of `body`.

- When `body` raises an ordinary error, the step ends with `:raised` and the error is raised
  again. A `:test/failure` is the one that `testing` made, with `name` before its message.
- `name` is evaluated once, before the step begins.
- A cancellation or a limit that ends `body` ends no step: the report shows it begun.
- A step is to the report what `testing` is to a message: `testing` alone writes nothing.

### `with-environment`

`(with-environment [name environment directories timeout] body…)` starts the environment, binds
`name` to it for `body`, and ends it in a `finally` block with the same `timeout`.

- The vector has exactly four forms and `name` is a symbol without namespace: anything else is a
  `:syntax` error, `with-environment: expected [name environment directories timeout]`, whose
  data is `{:form FORM}`, `FORM` being the form written where the vector is expected, whatever
  it is.
- `timeout` is evaluated once.
- An error of `end` in the `finally` block replaces the one in flight, as for any `finally`.
- It is a convenience for a procedure that starts many environments: nothing rests on the end,
  since what a procedure leaves started ends with the run.

### `plain-fields`

```
{:directory "." :environment {} :input nil}
```

### `succeeded`

`(succeeded result)` gives `result` when its `:exit` is `0`. Otherwise it raises a
`:test/failure` error whose data is `{:result RESULT}` and whose message is, in order:

1. `the command exited with status N` or `the command was killed by signal N`;
2. `, standard error: TEXT`, when `:stderr` is a string that is not empty, `TEXT` being its last
   2,000 characters at most.

**`succeeded` is a macro**, as `is` is: an assertion is located where it is written. The error
is located at the call of `succeeded`, in the scenario, and the first frame of its trace is the
`expansion` frame `succeeded`, whose site is that call: there is no `call` frame of that name.
`result` is evaluated once. As a macro it is no value: it is written at the head of a form and
is not passed to a function.

## Conformance

`tests/modules/scenario-test.sexp` is the tests of `test.scenario`, written with
`sexp-lang.test` as tests with parameters and run by the runner itself against a [backend made
for tests](backends.md#conformance-tests). They check each row of the table and each rule of
this document: that each bound name is the native, the events of a step that returns and of one
that raises, the message that `testing` gives a failure inside a step, the nesting of steps,
the end of an environment by `with-environment` when its body returns and when it raises, and
the three messages of `succeeded`, each located at its call with its `expansion` frame.
