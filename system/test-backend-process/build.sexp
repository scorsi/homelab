(ns build
  {:project "test-backend-process" :product "test"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-binary ocaml-library ocaml-test library-fields test-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge library-fields
      {:archive "test_backend_process"
       :c-stubs [(glob "src/*_stubs.c")]
       :c-flags strict-flags
       :stdlib-libraries ["unix"]
       :links ["sexp-lang:library" "test-engine:library" "test-runner:library"]})))

(deftarget isolation
  (ocaml-test
    (merge test-fields
      {:executable :restorable
       :srcs ["tests/isolation_test.ml"]
       :c-stubs ["tests/isolation_probe.c"]
       :c-flags strict-flags
       :links ["sexp-lang:library" "test-engine:library" "test-runner:library"
               "test-runner:conformance" library]
       :stdlib-libraries ["unix"]
       :c-link-flags []
       :wrap-symbols ["unshare"]
       :run-srcs []})))

(deftarget relocatable-probe
  (ocaml-binary
    {:srcs ["tests/relocatable_probe.ml"]
     :links ["test-engine:library"]
     :flags []
     :stdlib-libraries ["unix"]
     :c-link-flags []
     :output "relocatable-probe"
     :distribution :relocatable}))
