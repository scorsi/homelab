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

; The tool with which the scenario distribution of build-systemtest examines files.
(deftarget ^{:export :product} inspector
  (ocaml-binary
    {:output "inspector"
     :distribution :relocatable
     :srcs ["src/inspector.ml" "src/inspector/files.ml" "src/inspector/index_entry.ml"
            "src/inspector/action.ml" "src/inspector/vectors.ml"
             "src/inspector/data.ml" "src/inspector/definitions.ml"
             "src/inspector/build_format.ml" "src/inspector/build_format.mli"
             "src/inspector/summary.ml" "src/inspector/summary.mli"
             "src/inspector/bundle.ml" "src/inspector/bundle.mli"
             "src/inspector/report.ml" "src/inspector/report.mli"]
     :flags compile-flags
     :links []
     :stdlib-libraries ["unix"]
     :c-link-flags []}))
