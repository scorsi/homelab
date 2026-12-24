(ns build
  {:project "test-cli" :product "test"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary compile-flags]]
            [build.rust :refer [archive-link-flags]]))

(deftarget command
  (ocaml-binary
    {:output "test-command"
     :distribution :relocatable
     :srcs ["src/arguments.ml" "src/arguments.mli"
            "src/configuration.ml" "src/configuration.mli"
            "src/backends.ml" "src/command.ml"]
     :flags compile-flags
     ; The OCaml libraries in initialisation order, then the archive of the store.
     :links ["sexp-lang:library" "content-addressed-store:ocaml-binding" "test-engine:library"
             "test-runner:library" "test-backend-process:library"
             "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags archive-link-flags}))

; The runner opens no store: it links neither its binding nor its archive.
(deftarget ^{:export :public} runner
  (ocaml-binary
    {:output "test-runner"
     :distribution :relocatable
     :srcs ["src/backends.ml" "src/runner.ml"]
     :flags compile-flags
     :links ["sexp-lang:library" "test-engine:library" "test-runner:library"
             "test-backend-process:library"]
     :stdlib-libraries ["unix"]
     :c-link-flags []}))
