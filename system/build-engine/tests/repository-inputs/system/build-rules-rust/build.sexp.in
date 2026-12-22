(build-language 3)
(project "build-rules-rust" #:product "build")
(export #:target ":library" #:visibility 'product)

(ocaml-library "library"
  #:archive "build_rules_rust"
  #:stdlib-libraries '()
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '("build-lang:library" "build-engine:library"))
