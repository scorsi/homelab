(ns build
  {:project "package-cli" :product "package"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary compile-flags src-modules]]
            [build.rust :refer [archive-link-flags]]))

(deftarget ^{:export :product} hlab-package
  (ocaml-binary
    {:output "hlab-package"
     :distribution :relocatable
     :srcs src-modules
     :flags compile-flags
     ; What a program that contains package-manager:library links: the OCaml libraries in
     ; initialisation order, then the archive of the store; and the toolchain libraries that the
     ; library uses.
     :links ["sexp-lang:library" "content-addressed-store:ocaml-binding" "package-manager:library"
             "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags archive-link-flags}))
