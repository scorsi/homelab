(ns build
  {:project "build-rules-ocaml" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-library]]
            [build.ocaml.backend :refer [backend-library-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge backend-library-fields
      {:archive "build_rules_ocaml"})))
