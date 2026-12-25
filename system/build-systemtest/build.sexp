(ns build
  {:project "build-systemtest" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.files :refer [files]]))

(deftarget evaluation-config
  (files {:kind :data :role "config" :srcs ["fixtures/evaluation/config"]}))

(deftarget language-project
  (files {:kind :data :role "project" :srcs ["fixtures/evaluation/workspace/foundation/sexp-lang/project.sexp"]}))

(deftarget engine-project
  (files {:kind :data :role "project" :srcs ["fixtures/evaluation/workspace/system/build-engine/project.sexp"]}))

(deftarget sample-project
  (files {:kind :data
          :role "project"
          :srcs ["fixtures/evaluation/workspace/system/sample/project.sexp"
                 "fixtures/evaluation/workspace/system/sample/greeting.txt"
                 "fixtures/evaluation/workspace/system/sample/farewell.txt"]}))

(deftarget fresh-state
  (files {:kind :data :role "state" :srcs ["fixtures/fresh/state/fixture.txt"]}))

(deftarget distribution-field
  (files {:kind :data
          :role "project"
          :srcs ["fixtures/distribution-field/project.sexp"
                 "fixtures/distribution-field/main.ml"]}))

(deftarget traces
  (files {:kind :data :role "traces" :srcs ["fixtures/traces/README"]}))

(deftarget inspector-index-entries
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/index-entry/valid.entry"
                 "fixtures/inspector/index-entry/short-header.entry"
                 "fixtures/inspector/index-entry/wrong-header.entry"
                 "fixtures/inspector/index-entry/invalid-utf8.entry"
                 "fixtures/inspector/index-entry/name-space.entry"
                 "fixtures/inspector/index-entry/name-line-feed.entry"
                 "fixtures/inspector/index-entry/bad-executable.entry"
                 "fixtures/inspector/index-entry/truncated-checksum.entry"
                 "fixtures/inspector/index-entry/unused-bytes.entry"
                 "fixtures/inspector/index-entry/out-of-order.entry"
                 "fixtures/inspector/index-entry/duplicate-name.entry"
                 "fixtures/inspector/index-entry/bad-kind.entry"
                 "fixtures/inspector/index-entry/bad-algorithm.entry"]}))

(deftarget inspector-data-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/data/values.sexp"
                 "fixtures/inspector/data/empty.sexp"
                 "fixtures/inspector/data/empty-map.sexp"
                 "fixtures/inspector/data/not-a-map.sexp"
                 "fixtures/inspector/data/nested-order.sexp"
                 "fixtures/inspector/data/duplicate-key.sexp"
                 "fixtures/inspector/data/non-keyword.sexp"
                 "fixtures/inspector/data/no-final-lf.sexp"
                 "fixtures/inspector/data/first-bad-line.sexp"
                 "fixtures/inspector/data/odd-map.sexp"
                 "fixtures/inspector/data/open-bracket.sexp"
                 "fixtures/inspector/data/open-string.sexp"
                 "fixtures/inspector/data/trailing-form.sexp"
                 "fixtures/inspector/data/dispatch.sexp"
                 "fixtures/inspector/data/quote.sexp"
                 "fixtures/inspector/data/metadata.sexp"
                 "fixtures/inspector/data/deref.sexp"
                 "fixtures/inspector/data/unquote.sexp"
                 "fixtures/inspector/data/backslash.sexp"
                 "fixtures/inspector/data/comment.sexp"
                 "fixtures/inspector/data/invalid-utf8.sexp"]}))

(deftarget inspector-definitions-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/definitions/module.sexp"
                 "fixtures/inspector/definitions/unmatched-bracket.sexp"
                 "fixtures/inspector/definitions/unclosed-string.sexp"]}))
