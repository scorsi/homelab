(ns build
  {:project "build-rules-rust" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.engine :refer [backend-links]]
            [build.ocaml :refer [ocaml-library pure-library-fields]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge pure-library-fields
      {:archive "build_rules_rust"
       :links backend-links})))
