(ns build.c
  "The C rules, for the callers of a C ABI, which use the c toolchain, and the C compiler flags of
  the repository."
  {:export :public}
  (:require [build.native :as native]))

(def ^{:doc "The unnamed target value of a C test, which compiles and links a program and runs it.
  fields is a map of these fields, all required:
  :srcs, a set of paths of .c files;
  :flags, a sequence of compiler flags among those that the rule accepts, without repetition;
  :links, a sequence without repetition of the targets that give it C headers and static archives,
  in link order;
  :c-link-flags, a sequence of C linker flags among those that the rule accepts, without
  repetition."
       :arglists '([fields])}
  c-test
  native/c-test)

(def ^{:doc "The C compiler flags of the repository, the value of :flags for a C test and of
  :c-flags for OCaml stubs: optimized code, in which a warning is an error."}
  strict-flags
  ["-O2" "-Wall" "-Wextra" "-Werror"])
