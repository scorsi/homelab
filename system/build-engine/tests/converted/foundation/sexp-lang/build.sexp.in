(ns build
  {:project "sexp-lang" :product "sexp-lang"}
  (:require [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-test]]))

(deftarget ^{:export :public} library
  (ocaml-library
    {:archive "sexp_lang"
     :stdlib-libraries []
     :srcs [(glob "src/*.ml") (glob "src/*.mli")]
     :c-stubs []
     :c-flags []
     :flags []
     :links []}))

(deftarget numbers
  (ocaml-test
    {:executable :internal
     :srcs ["tests/number_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs [(glob "tests/corpus/numbers/*.tsv")]}))

(deftarget values
  (ocaml-test
    {:executable :internal
     :srcs ["tests/value_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs [(glob "tests/corpus/values/*.tsv")]}))

(deftarget reader
  (ocaml-test
    {:executable :internal
     :srcs ["tests/reader_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs [(glob "tests/corpus/reader/*.cases")]}))

(deftarget eval
  (ocaml-test
    {:executable :internal
     :srcs ["tests/eval_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs [(glob "tests/corpus/eval/*.cases")
                (glob "tests/corpus/macros/*.cases")]}))

(deftarget modules
  (ocaml-test
    {:executable :internal
     :srcs ["tests/module_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs [(glob "tests/corpus/modules/*.cases")]}))

(deftarget kernel
  (ocaml-test
    {:executable :internal
     :srcs ["tests/kernel_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs [(glob "tests/corpus/kernel/*.cases")]}))

; The check that sexp-lang.core is written in definition order, over the kernel alone.
(deftarget core-order
  (ocaml-test
    {:executable :internal
     :srcs ["tests/core_order_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["modules/core.sexp"]}))

; The tests written in the language: one run per library namespace, whose run sources are its
; test namespace and the library modules it loads.
(deftarget lang-kernel
  (ocaml-test
    {:executable :internal
     :srcs ["tests/lang_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["tests/modules/kernel-test.sexp"]}))

(deftarget lang-core
  (ocaml-test
    {:executable :internal
     :srcs ["tests/lang_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["tests/modules/core-test.sexp"
                "modules/core.sexp"
                "modules/test.sexp"]}))

(deftarget lang-test
  (ocaml-test
    {:executable :internal
     :srcs ["tests/lang_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["tests/modules/test-test.sexp"
                "modules/core.sexp"
                "modules/test.sexp"]}))

(deftarget lang-string
  (ocaml-test
    {:executable :internal
     :srcs ["tests/lang_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["tests/modules/string-test.sexp"
                "modules/core.sexp"
                "modules/test.sexp"
                "modules/string.sexp"]}))

(deftarget lang-set
  (ocaml-test
    {:executable :internal
     :srcs ["tests/lang_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["tests/modules/set-test.sexp"
                "modules/core.sexp"
                "modules/test.sexp"
                "modules/set.sexp"]}))

(deftarget lang-walk
  (ocaml-test
    {:executable :internal
     :srcs ["tests/lang_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["tests/modules/walk-test.sexp"
                "modules/core.sexp"
                "modules/test.sexp"
                "modules/walk.sexp"]}))

; The second host: its own native interface and capability, and the descriptions.
(deftarget host
  (ocaml-test
    {:executable :internal
     :srcs ["tests/host_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links [library]
     :stdlib-libraries []
     :c-link-flags []
     :wrap-symbols []
     :run-srcs ["modules/core.sexp"]}))
