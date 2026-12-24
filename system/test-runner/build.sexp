(ns build
  {:project "test-runner" :product "test"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-library pure-library-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge pure-library-fields
      {:archive "test_runner"
       :stdlib-libraries ["unix"]
       :links ["sexp-lang:library" "test-engine:library"]})))
