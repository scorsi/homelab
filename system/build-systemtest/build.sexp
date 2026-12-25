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
