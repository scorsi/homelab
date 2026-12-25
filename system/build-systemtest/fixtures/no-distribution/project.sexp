(ns build
  {:project "no-distribution" :product "no-distribution"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary compile-flags]]))

(deftarget program
  (ocaml-binary
    {:output "program"
     :srcs ["main.ml"]
     :flags compile-flags
     :links []
     :stdlib-libraries []
     :c-link-flags []}))
