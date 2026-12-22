(build-language 3)
(project "build-cli" #:product "build")

(ocaml-binary "hlab-build"
  #:output "hlab-build"
  #:distribution 'relocatable
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:flags '()
  #:links '("sexp-lang:library" "build-lang:library" "build-engine:library" "build-rules-rust:library"
            "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"))
