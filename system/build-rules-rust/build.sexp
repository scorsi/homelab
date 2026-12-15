(build-language 2)
(project "build-rules-rust" #:product "build")
(alias "library" #:target ":library")

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform "x86_64-unknown-linux-gnu"
  #:archive "build_rules_rust"
  #:modules '("src/rust_rules.ml" "src/rust_rules.mli")
  #:stdlib '("List" "Option" "Printf" "String")
  #:flags '()
  #:links '("build-lang:library" "build-engine:library"))
