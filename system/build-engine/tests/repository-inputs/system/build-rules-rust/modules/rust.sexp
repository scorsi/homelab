(ns build.rust
  "The Rust rules, which use the rust toolchain, and the Rust conventions of the repository: maps of
  fields that a target merges with its own, and the link flags of a static archive."
  {:export :public}
  (:require [build.native :as native]))

(def ^{:doc "The unnamed target value of a Rust library (rlib). fields is a map of these fields,
  all required:
  :edition, a string, the Rust edition;
  :optimize, a string, the optimization level;
  :crate, a string, the crate name;
  :flags, a sequence of compiler flags among those that the rule accepts, without repetition;
  :features, a set of feature names;
  :cfgs, a set of strings NAME or NAME=\"VALUE\";
  :root, the path of the crate root, which must be among the sources;
  :srcs, a set of paths and globs;
  :links, a sequence without repetition of the targets whose outputs it consumes, in link order."
       :arglists '([fields])}
  rust-library
  native/rust-library)

(def ^{:doc "The unnamed target value of a Rust static archive with a C ABI. fields is a map of
  these fields, all required: :edition, :optimize, :crate, :flags, :features, :cfgs, :root, :srcs
  and :links, as for rust-library."
       :arglists '([fields])}
  rust-staticlib
  native/rust-staticlib)

(def ^{:doc "The unnamed target value of a Rust executable. fields is a map of these fields, all
  required: :edition, :optimize, :crate, :flags, :features, :cfgs, :root, :srcs and :links, as for
  rust-library, and :output, the file name of the executable."
       :arglists '([fields])}
  rust-binary
  native/rust-binary)

(def ^{:doc "The unnamed target value of a Rust test, which compiles the crate as a test program
  and runs it. fields is a map of these fields, all required: :edition, :optimize, :crate, :flags,
  :features, :cfgs, :root, :srcs and :links, as for rust-library, and :run-srcs, a set of paths and
  globs present when the test runs."
       :arglists '([fields])}
  rust-test
  native/rust-test)

; What every Rust target of the repository states alike.
(def ^:private crate-fields
  {:edition "2024"
   :features []
   :cfgs []})

(def ^{:doc "The fields :edition, :features, :cfgs and :optimize of an optimized Rust target. The
  target adds the other fields of its rule."}
  optimized-fields
  (assoc crate-fields :optimize "2"))

(def ^{:doc "The fields :edition, :features, :cfgs, :optimize and :flags of a Rust test, compiled
  without optimization and without a flag. The target adds the other fields of rust-test."}
  test-fields
  (assoc crate-fields :optimize "0" :flags []))

(def ^{:doc "The C linker flags that a Rust static archive requires of the program that links it, as
  the value of :c-link-flags: the system libraries that the Rust standard library uses."}
  archive-link-flags
  ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"])
