(ns build
  {:project "sexp-lang" :product "sexp-lang"}
  (:require [build.core :refer [deftarget glob]]
            [build.files :refer [files]]
            [build.ocaml :refer [ocaml-library ocaml-test pure-library-fields test-fields]]))

(deftarget ^{:export :public} library
  (ocaml-library
    (merge pure-library-fields
      {:archive "sexp_lang"
       :links []})))

; The modules of the language as files, for the workspaces that tests make. The files rule takes
; paths and no glob: a module added under modules/ is added here.
(deftarget ^{:export :public} library-modules
  (files
    {:kind :data
     :role "modules"
     :srcs ["modules/core.sexp"
            "modules/set.sexp"
            "modules/string.sexp"
            "modules/test.sexp"
            "modules/walk.sexp"]}))

(defn library-test
  "The target value of a test of the library: the program, a path, run with run-srcs present."
  [program run-srcs]
  (ocaml-test
    (merge test-fields
      {:executable :internal
       :srcs [program]
       :links [library]
       :stdlib-libraries []
       :c-link-flags []
       :run-srcs run-srcs})))

(deftarget numbers
  (library-test "tests/number_test.ml" [(glob "tests/corpus/numbers/*.tsv")]))

(deftarget values
  (library-test "tests/value_test.ml" [(glob "tests/corpus/values/*.tsv")]))

(deftarget reader
  (library-test "tests/reader_test.ml" [(glob "tests/corpus/reader/*.cases")]))

(deftarget eval
  (library-test "tests/eval_test.ml"
    [(glob "tests/corpus/eval/*.cases")
     (glob "tests/corpus/macros/*.cases")]))

(deftarget modules
  (library-test "tests/module_test.ml" [(glob "tests/corpus/modules/*.cases")]))

(deftarget kernel
  (library-test "tests/kernel_test.ml" [(glob "tests/corpus/kernel/*.cases")]))

; The check that sexp-lang.core is written in definition order, over the kernel alone.
(deftarget core-order
  (library-test "tests/core_order_test.ml" ["modules/core.sexp"]))

; The tests written in the language: one run per library namespace, whose run sources are its
; test namespace and the library modules it loads.
(deftarget lang-kernel
  (library-test "tests/lang_test.ml" ["tests/modules/kernel-test.sexp"]))

(deftarget lang-core
  (library-test "tests/lang_test.ml"
    ["tests/modules/core-test.sexp"
     "modules/core.sexp"
     "modules/test.sexp"]))

(deftarget lang-test
  (library-test "tests/lang_test.ml"
    ["tests/modules/test-test.sexp"
     "modules/core.sexp"
     "modules/test.sexp"]))

(deftarget lang-string
  (library-test "tests/lang_test.ml"
    ["tests/modules/string-test.sexp"
     "modules/core.sexp"
     "modules/test.sexp"
     "modules/string.sexp"]))

(deftarget lang-set
  (library-test "tests/lang_test.ml"
    ["tests/modules/set-test.sexp"
     "modules/core.sexp"
     "modules/test.sexp"
     "modules/set.sexp"]))

(deftarget lang-walk
  (library-test "tests/lang_test.ml"
    ["tests/modules/walk-test.sexp"
     "modules/core.sexp"
     "modules/test.sexp"
     "modules/walk.sexp"]))

; The host of the tests written in the language, given modules of its own: the parameters of a
; test and the shapes around them.
(deftarget lang-host-parameters
  (ocaml-test
    (merge test-fields
      {:executable :internal
       :srcs ["tests/lang_host_parameters_test.ml" "tests/lang_test.ml"]
       :links [library]
       :stdlib-libraries ["unix"]
       :c-link-flags []
       :run-srcs [(glob "tests/host-parameters/*/*")
                  "modules/core.sexp"
                  "modules/test.sexp"]})))

; The second host: its own native interface and capability, and the descriptions.
(deftarget host
  (library-test "tests/host_test.ml" ["modules/core.sexp"]))
