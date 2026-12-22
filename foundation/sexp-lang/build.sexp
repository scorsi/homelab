(build-language 3)
(project "sexp-lang" #:product "sexp-lang")

(ocaml-library "library"
  #:archive "sexp_lang"
  #:stdlib-libraries '()
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '())

(ocaml-test "numbers"
  #:executable 'internal
  #:srcs '("tests/number_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs (list (glob "tests/corpus/numbers/*.tsv")))

(ocaml-test "values"
  #:executable 'internal
  #:srcs '("tests/value_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs (list (glob "tests/corpus/values/*.tsv")))

(ocaml-test "reader"
  #:executable 'internal
  #:srcs '("tests/reader_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs (list (glob "tests/corpus/reader/*.cases")))

(ocaml-test "eval"
  #:executable 'internal
  #:srcs '("tests/eval_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs (list (glob "tests/corpus/eval/*.cases")
                   (glob "tests/corpus/macros/*.cases")))

(ocaml-test "modules"
  #:executable 'internal
  #:srcs '("tests/module_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs (list (glob "tests/corpus/modules/*.cases")))

(ocaml-test "kernel"
  #:executable 'internal
  #:srcs '("tests/kernel_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs (list (glob "tests/corpus/kernel/*.cases")))

; The check that sexp-lang.core is written in definition order, over the kernel alone.
(ocaml-test "core-order"
  #:executable 'internal
  #:srcs '("tests/core_order_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("lib/sexp-lang/core.sexp"))

; The tests written in the language: one run per library namespace, whose run sources are its
; test namespace and the library modules it loads.
(ocaml-test "lang-kernel"
  #:executable 'internal
  #:srcs '("tests/lang_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("tests/lang/sexp-lang/kernel-test.sexp"))

(ocaml-test "lang-core"
  #:executable 'internal
  #:srcs '("tests/lang_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("tests/lang/sexp-lang/core-test.sexp"
               "lib/sexp-lang/core.sexp"
               "lib/sexp-lang/test.sexp"))

(ocaml-test "lang-test"
  #:executable 'internal
  #:srcs '("tests/lang_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("tests/lang/sexp-lang/test-test.sexp"
               "lib/sexp-lang/core.sexp"
               "lib/sexp-lang/test.sexp"))

(ocaml-test "lang-string"
  #:executable 'internal
  #:srcs '("tests/lang_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("tests/lang/sexp-lang/string-test.sexp"
               "lib/sexp-lang/core.sexp"
               "lib/sexp-lang/test.sexp"
               "lib/sexp-lang/string.sexp"))

(ocaml-test "lang-set"
  #:executable 'internal
  #:srcs '("tests/lang_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("tests/lang/sexp-lang/set-test.sexp"
               "lib/sexp-lang/core.sexp"
               "lib/sexp-lang/test.sexp"
               "lib/sexp-lang/set.sexp"))

(ocaml-test "lang-walk"
  #:executable 'internal
  #:srcs '("tests/lang_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("tests/lang/sexp-lang/walk-test.sexp"
               "lib/sexp-lang/core.sexp"
               "lib/sexp-lang/test.sexp"
               "lib/sexp-lang/walk.sexp"))

; The second host: its own native interface and capability, and the descriptions.
(ocaml-test "host"
  #:executable 'internal
  #:srcs '("tests/host_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '("lib/sexp-lang/core.sexp"))
