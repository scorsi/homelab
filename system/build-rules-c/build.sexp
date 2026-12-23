(ns build
  {:project "build-rules-c" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.engine :refer [backend-links]]
            [build.ocaml :refer [ocaml-library pure-library-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge pure-library-fields
      {:archive "build_rules_c"
       :links backend-links})))
