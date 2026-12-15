(build-language 2)
(project "build-engine" #:product "build")
(alias "library" #:target ":library")

(define target-platform "x86_64-unknown-linux-gnu")
(define c-flags '("-O2" "-Wall" "-Wextra" "-Werror"))

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform target-platform
  #:archive "build_engine"
  #:c-stubs (list (glob "src/*_stubs.c"))
  #:c-flags c-flags
  #:stdlib-libraries '("unix")
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:flags '()
  #:links '("build-lang:library" "content-addressed-store:header"))

(ocaml-test "boundary"
  #:visibility 'project
  #:toolchain 'ocaml
  #:platform target-platform
  #:executable 'restorable
  #:srcs '("tests/boundary.ml")
  #:c-stubs '("tests/ownership.c")
  #:c-flags c-flags
  #:flags '()
  #:links '("build-lang:library" ":library" "build-rules-rust:library" "build-rules-ocaml:library"
            "build-rules-c:library" "content-addressed-store:header" "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl")
  #:wrap-symbols '("hlab_cas_abi_version" "hlab_cas_store_create" "hlab_cas_store_open" "hlab_cas_store_close"
                  "hlab_cas_hash_file" "hlab_cas_put_file" "hlab_cas_contains"
                  "hlab_cas_materialize_blob" "hlab_cas_error_free" "hlab_cas_blake3")
  #:run-srcs (list "tests/fixtures/ocaml-discovery.sexp.in" "tests/vectors/config.in"
                   "tests/vectors/driver.sh" "tests/vectors/expected.tsv" "tests/vectors/launcher.sh"
                   (glob "tests/vectors/workspace/**")))
