(ns build
  {:project "build-rules-ocaml" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.engine :refer [backend-links]]
            [build.ocaml :refer [ocaml-library pure-library-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge pure-library-fields
      {:archive "build_rules_ocaml"
       :links backend-links})))
