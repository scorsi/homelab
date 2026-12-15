(build-language 2)
(project "build-rules-ocaml" #:product "build")
(alias "library" #:target ":library")

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform "x86_64-unknown-linux-gnu"
  #:archive "build_rules_ocaml"
  #:modules '("src/c_rules.ml" "src/c_rules.mli" "src/ocaml_rules.ml" "src/ocaml_rules.mli")
  #:stdlib '("Filename" "List" "Map" "Option" "Printf" "Set" "String")
  #:flags '()
  #:links '("build-lang:library" "build-engine:library"))
