(ns build
  {:project "package-manager" :product "package"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library library-fields]]))

; The libraries of the OCaml distribution that the library uses, and so every program that
; contains it.
(def toolchain-libraries ["unix"])

(deftarget library
  (ocaml-library
    (merge library-fields
      {:archive "package_manager"
       :c-stubs [(glob "src/*_stubs.c")]
       :c-flags strict-flags
       :stdlib-libraries toolchain-libraries
       :links ["sexp-lang:library" "content-addressed-store:ocaml-binding"]})))
