(build-language 2)
(project "build-lang" #:product "build")
(alias "library" #:target ":library")

(define target-platform "x86_64-unknown-linux-gnu")

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform target-platform
  #:archive "build_lang"
  #:stdlib-libraries '()
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '())

(ocaml-test "interpreter"
  #:visibility 'project
  #:toolchain 'ocaml
  #:platform target-platform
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
