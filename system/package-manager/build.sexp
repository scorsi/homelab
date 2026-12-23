(ns build
  {:project "package-manager" :product "package"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-binary ocaml-test library-fields test-fields
                                 compile-flags]]
            [build.rust :refer [archive-link-flags]]))

; The libraries of the OCaml distribution that the library uses, and so every program that
; contains it.
(def toolchain-libraries ["unix"])

(deftarget library
  (ocaml-library
    (merge library-fields
      {:archive "package_manager"
       :c-stubs [(glob "src/*_stubs.c")]
       :c-flags strict-flags
       :stdlib-libraries toolchain-libraries
       :links ["sexp-lang:library" "content-addressed-store:ocaml-binding"]})))

; The value of :links for a program that contains the library: the OCaml libraries in
; initialisation order, then the archive of the store.
(def program-links
  ["sexp-lang:library" "content-addressed-store:ocaml-binding" library
   "content-addressed-store:archive"])

(deftarget hlab-package
  (ocaml-binary
    {:output "hlab-package"
     :distribution :relocatable
     :srcs [(glob "bin/*.ml")]
     :flags compile-flags
     :links program-links
     :stdlib-libraries toolchain-libraries
     :c-link-flags archive-link-flags}))

(def package-test-fields
  (merge test-fields
    {:executable :internal
     :links ["sexp-lang:library" "content-addressed-store:ocaml-binding"
             library "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags archive-link-flags}))

(defn package-test [source fixtures]
  (ocaml-test
    (merge package-test-fields
      {:srcs ["tests/test_support.ml" source]
       :run-srcs fixtures})))

(deftarget node-formats
  (package-test "tests/node_test.ml" ["tests/vectors/accepted.tsv" "tests/vectors/refused.tsv"]))

(deftarget native
  (package-test "tests/native_test.ml" [(glob "tests/corpus/native/*.cases")]))

(deftarget host
  (package-test "tests/host_test.ml" [(glob "modules/**")]))

(deftarget artifact-report
  (package-test "tests/artifact_report_test.ml" []))

(deftarget candidate-plan
  (package-test "tests/plan_test.ml" []))

(deftarget installation
  (ocaml-test
    (merge package-test-fields
      {:srcs ["tests/test_support.ml" "tests/installation_test.ml"]
       :c-stubs ["tests/installation_fault.c"]
       :c-flags strict-flags
       :wrap-symbols ["rmdir" "lstat64"]
       :run-srcs []})))

