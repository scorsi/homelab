(ns build
  {:project "package-manager" :product "package"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-binary library-fields compile-flags]]
            [build.rust :refer [archive-link-flags]]))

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

; The value of :links for a program that contains the library: the OCaml libraries in
; initialisation order, then the archive of the store.
(def program-links
  ["sexp-lang:library" "content-addressed-store:ocaml-binding" library
   "content-addressed-store:archive"])

(deftarget hlab-package
  (ocaml-binary
    {:output "hlab-package"
     :distribution :relocatable
     :srcs [(glob "bin/*.ml")]
     :flags compile-flags
     :links program-links
     :stdlib-libraries toolchain-libraries
     :c-link-flags archive-link-flags}))
