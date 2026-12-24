# Package native corpus

These are conformance cases for `package.native`, derived from the [package file
reference](../../../docs/package-files.md#conformance-tests). The runner is
`tests/native_test.ml`, built and run by `package-manager:native`.

Each `case ID` starts a case. One `in TEXT` line supplies the module body, after
the fixed first line `(ns package (:require [package.native :as n]))`. The source
is named `native-test`, so the body starts at line 2. Columns are one-based and
count Unicode scalar values. Empty lines and lines starting with `#` are ignored.

Each case has one verbatim expectation:

- `value TEXT` for the printed value of the definition `result`.
- `error :CATEGORY MESSAGE` followed by `at LINE:COLUMN` for an uncaught error.
- `refused LINE:COLUMN MESSAGE` for an analysis refusal.

The runner evaluates each case twice in fresh evaluations and checks that both
outcomes agree.
