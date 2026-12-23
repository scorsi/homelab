(ns build
  {:project "build-cli" :product "build"}
  (:require [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-binary]]))

(deftarget hlab-build
  (ocaml-binary
    {:output "hlab-build"
     :distribution :relocatable
     :srcs [(glob "src/*.ml") (glob "src/*.mli")]
     :flags []
     :links ["sexp-lang:library" "build-lang:library" "build-engine:library"
             "build-rules-rust:library" "build-rules-ocaml:library" "build-rules-c:library"
             "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]}))
