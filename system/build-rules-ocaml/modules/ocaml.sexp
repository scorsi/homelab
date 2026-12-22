(ns build.ocaml
  "The OCaml rules. They use the ocaml toolchain."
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
