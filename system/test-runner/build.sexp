(ns build
  {:project "test-runner" :product "test"}
  (:require [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-test pure-library-fields test-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge pure-library-fields
      {:archive "test_runner"
       :stdlib-libraries ["unix"]
       :links ["sexp-lang:library" "test-engine:library"]})))

(def runner-links ["sexp-lang:library" "test-engine:library" library])

(deftarget ^{:export :product} conformance
  (ocaml-library
    (merge pure-library-fields
      {:srcs ["tests/conformance.ml" "tests/conformance.mli"]
       :archive "test_runner_conformance"
       :stdlib-libraries ["unix"]
       :links runner-links})))

(deftarget fake-backend
  (ocaml-library
    (merge pure-library-fields
      {:srcs ["tests/fake_backend.ml" "tests/fake_backend.mli"
              "tests/runner_test_support.ml"]
       :archive "test_runner_fake_backend"
       :stdlib-libraries ["unix"]
       :links runner-links})))

(def runner-test-fields
  (merge test-fields
    {:executable :internal :stdlib-libraries ["unix"] :c-link-flags []}))

(defn vector-test [source vectors]
  (ocaml-test
    (merge runner-test-fields
      {:srcs [source] :links runner-links :run-srcs vectors})))

(deftarget declaration
  (vector-test "tests/declaration_test.ml"
               ["tests/vectors/declaration-accepted.tsv" "tests/vectors/declaration-refused.tsv"
                "tests/vectors/host-paths-accepted.tsv" "tests/vectors/host-paths-refused.tsv"]))
(deftarget report
  (vector-test "tests/report_test.ml"
               ["tests/vectors/report-accepted.tsv" "tests/vectors/report-refused.tsv"]))

(defn runner-test [source fixtures]
  (ocaml-test
    (merge runner-test-fields
      {:srcs [source] :links (conj runner-links fake-backend) :run-srcs fixtures})))

(deftarget native (runner-test "tests/native_test.ml" []))

(deftarget fake-conformance
  (ocaml-test
    (merge runner-test-fields
      {:srcs ["tests/fixtures/fake_conformance_test.ml"]
       :links (conj runner-links conformance fake-backend)
       :run-srcs []})))

(deftarget runner
  (ocaml-test
    (merge runner-test-fields
      {:executable :restorable
       :srcs ["tests/runner_test.ml"]
       :links (conj runner-links fake-backend)
       :run-srcs [(glob "tests/modules/*.sexp") (glob "tests/fixtures/sexp-lang/*.sexp")
                  (glob "modules/*.sexp")]})))
