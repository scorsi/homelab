(build-language 3)
(project "build-rules-ocaml" #:product "build")
(export #:target ":library" #:visibility 'product)

(ocaml-library "library"
  #:archive "build_rules_ocaml"
  #:stdlib-libraries '()
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '("build-lang:library" "build-engine:library"))
