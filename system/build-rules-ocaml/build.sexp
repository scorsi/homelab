(ns build
  {:project "build-rules-ocaml" :product "build"}
  (:require [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library]]))

(deftarget ^{:export :product} library
  (ocaml-library
    {:archive "build_rules_ocaml"
     :stdlib-libraries []
     :srcs [(glob "src/*.ml") (glob "src/*.mli")]
     :c-stubs []
     :c-flags []
     :flags []
     :links ["build-lang:library" "build-engine:library"]}))
