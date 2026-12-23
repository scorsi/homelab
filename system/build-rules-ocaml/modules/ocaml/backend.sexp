(ns build.ocaml.backend
  "The OCaml library of a rule backend, which extends the engine and so links it."
  {:export :product}
  (:require [build.ocaml :refer [pure-library-fields]]))

(def ^{:doc "The fields of the library of a rule backend: those of pure-library-fields, and :links,
  which is the library of the engine. The target adds :archive."}
  backend-library-fields
  (assoc pure-library-fields :links ["build-engine:library"]))
