(ns build
  {:project "build-rules-c" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.engine :refer [backend-library-fields]]
            [build.ocaml :refer [ocaml-library]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge backend-library-fields
      {:archive "build_rules_c"})))
