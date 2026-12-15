(build-language 2)
(project "build-rules-ocaml" #:product "build")
(alias "library" #:target ":library")

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform "x86_64-unknown-linux-gnu"
  #:archive "build_rules_ocaml"
  #:stdlib-libraries '()
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '("build-lang:library" "build-engine:library"))
