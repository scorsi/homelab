(build-language 2)
(project "build-cli" #:product "build")

(ocaml-binary "hlab-build"
  #:visibility 'public
  #:toolchain 'ocaml
  #:platform "x86_64-unknown-linux-gnu"
  #:output "hlab-build"
  #:distribution 'relocatable
  #:srcs (list (glob "src/*.ml*"))
  #:flags '()
  #:links '("build-lang:library" "build-engine:library" "build-rules-rust:library" "build-rules-ocaml:library"
            "build-engine:platform-stubs" "build-engine:store-stubs" "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"))
