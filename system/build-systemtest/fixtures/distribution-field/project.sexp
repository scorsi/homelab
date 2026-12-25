(ns build
  {:project "distribution-field" :product "distribution-field"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary compile-flags]]))

(deftarget program
  (ocaml-binary
    {:output "program"
     :distribution :none
     :srcs ["main.ml"]
     :flags compile-flags
     :links []
     :stdlib-libraries []
     :c-link-flags []}))
