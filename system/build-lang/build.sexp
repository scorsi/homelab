(build-language 3)
(project "build-lang" #:product "build")
(export #:target ":library" #:visibility 'product)


(ocaml-library "library"
  #:archive "build_lang"
  #:stdlib-libraries '()
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '())

(ocaml-test "interpreter"
  #:executable 'internal
  #:srcs '("tests/interpreter.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '())
