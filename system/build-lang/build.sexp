(build-language 2)
(project "build-lang" #:product "build")
(alias "library" #:target ":library")

(define target-platform "x86_64-unknown-linux-gnu")

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform target-platform
  #:archive "build_lang"
  #:modules '("src/budget.ml" "src/declaration.ml" "src/declaration.mli" "src/declarations.ml"
              "src/evaluator.ml" "src/evaluator.mli" "src/lexical.ml" "src/number.ml" "src/reader.ml"
              "src/syntax.ml" "src/value.ml")
  #:stdlib '("Array" "Buffer" "Bytes" "Char" "Float" "Gc" "Hashtbl" "Int" "Int32" "Int64"
             "List" "Map" "Option" "Printf" "Set" "String" "Sys" "Uchar")
  #:flags '()
  #:links '())

(ocaml-test "interpreter"
  #:visibility 'project
  #:toolchain 'ocaml
  #:platform target-platform
  #:executable 'internal
  #:modules '("tests/interpreter.ml")
  #:stdlib '("Buffer" "Bytes" "Int32" "List" "Option" "Printf" "String" "Sys")
  #:flags '()
  #:links '(":library")
  #:stdlib-libraries '()
  #:c-link-flags '()
  #:wrap-symbols '()
  #:run-srcs '())
