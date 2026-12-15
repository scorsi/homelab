(build-language 2)
(project "build-rules-c" #:product "build")
(alias "library" #:target ":library")

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform "x86_64-unknown-linux-gnu"
  #:archive "build_rules_c"
  #:stdlib-libraries '()
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '("build-lang:library" "build-engine:library"))
