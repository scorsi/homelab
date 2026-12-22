(ns build
  {:project "build-lang" :product "build"}
  (:require [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-test]]))

(deftarget ^{:export :product} library
  (ocaml-library
    {:archive "build_lang"
     :stdlib-libraries []
     :srcs [(glob "src/*.ml") (glob "src/*.mli")]
     :c-stubs []
     :c-flags []
     :flags []
     :links []}))

(deftarget interpreter
  (ocaml-test
    {:executable :internal
     :srcs ["tests/interpreter.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs []}))
