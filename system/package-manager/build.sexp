(ns build
  {:project "package-manager" :product "package"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-library pure-library-fields]]))

(deftarget library
  (ocaml-library
    (merge pure-library-fields
      {:archive "package_manager"
       :links ["sexp-lang:library" "content-addressed-store:ocaml-binding"]})))
