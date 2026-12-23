(ns build
  {:project "build-rules-rust" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.engine :refer [backend-library-fields]]
            [build.ocaml :refer [ocaml-library]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge backend-library-fields
      {:archive "build_rules_rust"})))
