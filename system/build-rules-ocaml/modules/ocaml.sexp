(ns build.ocaml
  "The OCaml rules, which use the ocaml toolchain, and the OCaml conventions of the repository: maps
  of fields that a target merges with its own, and the values that they are made of."
  {:export :public}
  (:require [build.native :as native]))

(def ^{:doc "The unnamed target value of an OCaml library. fields is a map of these fields, all
  required:
  :srcs, a set of paths and globs of .ml and .mli files;
  :links, a sequence without repetition of the targets whose outputs it consumes, in link order;
  :flags, a sequence of compiler flags among those that the rule accepts, without repetition;
  :stdlib-libraries, a sequence without repetition of toolchain libraries, such as \"unix\";
  :archive, the leaf name of the .cmxa and .a outputs;
  :c-stubs, a set of paths and globs of .c sources;
  :c-flags, a sequence of C compiler flags without repetition."
       :arglists '([fields])}
  ocaml-library
  native/ocaml-library)

(def ^{:doc "The unnamed target value of an OCaml executable. fields is a map of these fields, all
  required: :srcs, :links, :flags and :stdlib-libraries, as for ocaml-library, and:
  :c-link-flags, a sequence of C linker flags among those that the rule accepts, without
  repetition;
  :output, the file name of the executable;
  :distribution, :none or :relocatable."
       :arglists '([fields])}
  ocaml-binary
  native/ocaml-binary)

(def ^{:doc "The unnamed target value of an OCaml test, which links a test program and runs it.
  fields is a map of these fields, all required: :srcs, :links, :flags, :stdlib-libraries, :c-stubs
  and :c-flags, as for ocaml-library, :c-link-flags, as for ocaml-binary, and:
  :run-srcs, a set of paths and globs present when the test runs;
  :wrap-symbols, a sequence without repetition of C function names that the linker wraps;
  :executable, :internal, or :restorable to export the executable too."
       :arglists '([fields])}
  ocaml-test
  native/ocaml-test)

(def ^{:doc "The OCaml compiler flags of the repository, the value of :flags for every OCaml
  target: none, which keeps the optimization across modules."}
  compile-flags
  [])

(def ^{:doc "The sources of a project whose code is in src/, the value of :srcs for its
  library or its executable: every .ml and .mli file directly in src/."}
  src-modules
  [(native/glob "src/*.ml") (native/glob "src/*.mli")])

(def ^{:doc "The fields :srcs and :flags of the library of a project. The target adds the other
  fields of ocaml-library."}
  library-fields
  {:srcs src-modules
   :flags compile-flags})

(def ^:private no-stubs
  {:c-stubs []
   :c-flags []})

(def ^{:doc "The fields :srcs, :flags, :c-stubs, :c-flags and :stdlib-libraries of the library of a
  project that has no C stubs and uses no toolchain library but stdlib. The target adds :archive and
  :links."}
  pure-library-fields
  (merge library-fields no-stubs {:stdlib-libraries []}))

(def ^{:doc "The fields :flags, :c-stubs, :c-flags and :wrap-symbols of a test that has no C stubs
  and wraps no C function. The target adds the other fields of ocaml-test."}
  test-fields
  (merge no-stubs {:flags compile-flags :wrap-symbols []}))
