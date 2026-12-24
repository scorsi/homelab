(ns build
  {:project "test-engine" :product "test"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-test library-fields test-fields]]))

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
     :links [library]
     :stdlib-libraries toolchain-libraries
     :c-link-flags []}))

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
  (reliability-test "tests/projects_test.ml" :internal))

(deftarget test-file
  (ocaml-test
    (merge engine-test-fields
      {:srcs ["tests/test_support.ml" "tests/test_file_test.ml"]
       :run-srcs [(glob "tests/corpus/test-files/*.cases")
                  (glob "tests/fixtures/sexp-lang/*.sexp")
                  "tests/fixtures/test-runner/scenario.sexp"
                  "modules/core.sexp"]})))
