(ns build
  {:project "test-cli" :product "test"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary compile-flags]]))

; The runner opens no store: it links neither its binding nor its archive.
(deftarget ^{:export :public} runner
  (ocaml-binary
    {:output "test-runner"
     :distribution :relocatable
     :srcs ["src/runner.ml"]
     :flags compile-flags
     :links ["sexp-lang:library" "test-engine:library" "test-runner:library"
             "test-backend-process:library"]
     :stdlib-libraries ["unix"]
     :c-link-flags []}))
