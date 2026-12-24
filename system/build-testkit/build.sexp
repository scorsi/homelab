(ns build
  {:project "build-testkit" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary compile-flags]]))

; The program that the scenario distribution of build-systemtest moves and runs.
(deftarget ^{:export :product} witness
  (ocaml-binary
    {:output "witness"
     :distribution :relocatable
     :srcs ["src/witness.ml"]
     :flags compile-flags
     :links []
     :stdlib-libraries []
     :c-link-flags []}))
