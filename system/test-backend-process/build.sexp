(ns build
  {:project "test-backend-process" :product "test"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library library-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge library-fields
      {:archive "test_backend_process"
       :c-stubs [(glob "src/*_stubs.c")]
       :c-flags strict-flags
       :stdlib-libraries ["unix"]
       :links ["sexp-lang:library" "test-engine:library" "test-runner:library"]})))
