(ns build
  {:project "test-engine" :product "test"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-binary ocaml-library ocaml-test library-fields test-fields]]
            [build.rust :refer [archive-link-flags]]))

; The libraries of the OCaml distribution that the library uses, and so every program that
; contains it.
(def toolchain-libraries ["unix"])

(deftarget ^{:export :product} library
  (ocaml-library
    (merge library-fields
      {:archive "test_engine"
       :c-stubs [(glob "src/*_stubs.c")]
       :c-flags strict-flags
       :stdlib-libraries toolchain-libraries
       :links ["sexp-lang:library" "content-addressed-store:ocaml-binding"]})))

(def engine-test-fields
  (merge test-fields
    {:executable :internal
     :links ["sexp-lang:library" "content-addressed-store:ocaml-binding" library
             "content-addressed-store:archive"]
     :stdlib-libraries toolchain-libraries
     :c-link-flags archive-link-flags}))

(defn engine-test [source fixtures]
  (ocaml-test
    (merge engine-test-fields
      {:srcs [source]
       :run-srcs fixtures})))

(deftarget statement
  (engine-test "tests/statement_test.ml"
    ["tests/vectors/statement-accepted.tsv" "tests/vectors/statement-refused.tsv"]))

(defn reliability-test [source executable]
  (ocaml-test
    (merge engine-test-fields
      {:srcs ["tests/test_support.ml" source]
       :executable executable
       :run-srcs []})))

(deftarget classification
  (reliability-test "tests/classification_test.ml" :internal))

(deftarget work
  (reliability-test "tests/work_test.ml" :internal))

(deftarget supervision
  (reliability-test "tests/supervision_test.ml" :restorable))

(deftarget projects
  (reliability-test "tests/projects_test.ml" :restorable))

(deftarget test-file
  (ocaml-test
    (merge engine-test-fields
      {:srcs ["tests/test_support.ml" "tests/test_file_test.ml"]
       :run-srcs [(glob "tests/corpus/test-files/*.cases")
                  (glob "tests/fixtures/sexp-lang/*.sexp")
                  "tests/fixtures/test-runner/scenario.sexp"
                  "modules/core.sexp"]})))

(deftarget run-key
  (ocaml-test
    (merge engine-test-fields
      {:srcs ["tests/test_support.ml" "tests/vectors/vector_support.ml" "tests/key_test.ml"]
       :run-srcs ["tests/vectors/key.tsv" "tests/vectors/key-refused.tsv"]})))

(def passes-sources ["tests/test_support.ml" "tests/vectors/vector_support.ml" "tests/passes_test.ml"])

(deftarget passes
  (ocaml-test
    (merge engine-test-fields
      {:srcs passes-sources
       :executable :restorable
       :run-srcs ["tests/vectors/pass-entry.tsv" "tests/vectors/pass-entry-refused.tsv"]})))

(deftarget artifact-report
  (reliability-test "tests/artifact_report_test.ml" :internal))

(deftarget plan
  (ocaml-test
    (merge engine-test-fields
      {:srcs ["tests/test_support.ml" "tests/plan_test.ml"]
       :executable :restorable
       :run-srcs ["tests/fixtures/sexp-lang/core.sexp"
                  "tests/fixtures/sexp-lang/test.sexp"
                  "modules/core.sexp"]})))

(deftarget request
  (ocaml-test
    (merge engine-test-fields
      {:srcs ["tests/test_support.ml" "tests/request_test.ml"]
       :executable :restorable
       :run-srcs ["tests/fixtures/sexp-lang/core.sexp"
                  "tests/fixtures/sexp-lang/test.sexp"
                  "tests/fixtures/request/runner.sh"
                  "modules/core.sexp"]})))

; Restore the trace driver even when the pass unit suite reports a failure.
(deftarget passes-probe
  (ocaml-binary
    {:output "passes-probe"
     :distribution :none
     :srcs passes-sources
     :flags (get engine-test-fields :flags)
     :links (get engine-test-fields :links)
     :stdlib-libraries toolchain-libraries
     :c-link-flags archive-link-flags}))
