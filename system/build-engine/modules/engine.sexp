(ns build.engine
  "What the engine, the rule backends and the programs that contain the engine link. The programs
  are the executable hlab-build and the tests of the engine."
  {:export :product})

(def ^{:doc "The toolchain libraries that the engine uses, the value of :stdlib-libraries for its
  library and for every program that contains it."}
  toolchain-libraries
  ["unix"])

(def ^{:doc "The value of :links for the library of a rule backend: the library of the engine, which
  a backend extends."}
  backend-links
  ["build-engine:library"])

(defn program-links
  "The value of :links for a program that contains the engine and every rule backend: their OCaml
  libraries in initialisation order, then headers, then the archive of the store. engine is the
  library of the engine: its target value in the build file that declares it, its label elsewhere.
  headers is a sequence of the C headers that the stubs of the program include, [] without stubs."
  [engine headers]
  (concat ["sexp-lang:library" "content-addressed-store:ocaml-binding" engine
           "build-rules-rust:library" "build-rules-ocaml:library" "build-rules-c:library"]
          headers
          ["content-addressed-store:archive"]))
