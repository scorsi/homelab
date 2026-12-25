(ns build
  {:project "package-testkit" :product "package"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary compile-flags]]))

; The tool with which the scenarios of package-systemtest read and write the store objects of
; the package manager. It is a second implementation: it links nothing of the workspace.
(deftarget ^{:export :product} tool
  (ocaml-binary
    {:output "tool"
     :distribution :relocatable
     :srcs ["src/tool.ml" "src/tool/layout.ml" "src/tool/store_tool.ml"
            "src/tool/node.ml" "src/tool/candidate.ml" "src/tool/vectors.ml"
            "src/tool/engine.ml"]
     :flags compile-flags
     :links []
     :stdlib-libraries ["unix"]
     :c-link-flags []}))
