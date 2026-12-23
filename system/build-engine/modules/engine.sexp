(ns build.engine
  "What the projects of the product build share to link the engine: the libraries of the rule
  backends, and the programs that contain the engine, which are the executable hlab-build and the
  tests of the engine."
  {:export :product}
  (:require [build.ocaml :refer [pure-library-fields]]
            [build.rust :refer [archive-link-flags]]))

(def ^{:doc "The fields of the library of a rule backend: those of pure-library-fields, and :links,
  which is the library of the engine. The target adds :archive."}
  backend-library-fields
  (assoc pure-library-fields :links ["build-engine:library"]))

(def ^{:doc "The toolchain libraries that the engine uses, the value of :stdlib-libraries for its
  library and for every program that contains it."}
  toolchain-libraries
  ["unix"])

(def ^{:doc "The fields :stdlib-libraries and :c-link-flags of a program that contains the engine
  and the store, which is a Rust static archive. The target adds the other fields of its rule."}
  program-fields
  {:stdlib-libraries toolchain-libraries
   :c-link-flags archive-link-flags})

(defn program-libraries
  "The OCaml libraries of a program that contains the engine and every rule backend, in
  initialisation order. engine is the library of the engine: its target value in the build file that
  declares it, its label elsewhere. The target adds the archive of the store after them."
  [engine]
  ["sexp-lang:library" engine
   "build-rules-rust:library" "build-rules-ocaml:library" "build-rules-c:library"])
