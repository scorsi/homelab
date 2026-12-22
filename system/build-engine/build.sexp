(build-language 3)
(project "build-engine" #:product "build")
(export #:target ":library" #:visibility 'product)

(define c-flags '("-O2" "-Wall" "-Wextra" "-Werror"))

(ocaml-library "library"
  #:archive "build_engine"
  #:c-stubs (list (glob "src/*_stubs.c"))
  #:c-flags c-flags
  #:stdlib-libraries '("unix")
  #:srcs (list (glob "src/*.ml") (glob "src/*.mli"))
  #:flags '()
  #:links '("sexp-lang:library" "build-lang:library" "content-addressed-store:header"))

(ocaml-test "boundary"
  #:executable 'restorable
  #:srcs '("tests/boundary.ml")
  #:c-stubs '("tests/ownership.c")
  #:c-flags c-flags
  #:flags '()
  #:links '("sexp-lang:library" "build-lang:library" ":library" "build-rules-rust:library"
            "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:header"
            "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl")
  #:wrap-symbols '("hlab_cas_abi_version" "hlab_cas_store_create" "hlab_cas_store_open" "hlab_cas_store_close"
                  "hlab_cas_hash_file" "hlab_cas_put_file" "hlab_cas_contains"
                  "hlab_cas_materialize_blob" "hlab_cas_error_free" "hlab_cas_blake3")
  #:run-srcs (list "tests/fixtures/ocaml-discovery.sexp.in" "tests/vectors/config.in"
                   "tests/vectors/driver.sh" "tests/vectors/expected.tsv" "tests/vectors/launcher.sh"
                   (glob "tests/vectors/workspace/**")))

(ocaml-test "native"
  #:executable 'internal
  #:srcs '("tests/native_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '("sexp-lang:library" "build-lang:library" ":library" "build-rules-rust:library"
            "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl")
  #:wrap-symbols '()
  #:run-srcs (list (glob "tests/corpus/native/*.cases")))

(ocaml-test "summary"
  #:executable 'internal
  #:srcs '("tests/summary_test.ml")
  #:c-stubs '("tests/ownership.c")
  #:c-flags c-flags
  #:flags '()
  #:links '("sexp-lang:library" "build-lang:library" ":library" "build-rules-rust:library"
            "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:header"
            "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl")
  #:wrap-symbols '("hlab_cas_abi_version" "hlab_cas_store_create" "hlab_cas_store_open" "hlab_cas_store_close"
                  "hlab_cas_hash_file" "hlab_cas_put_file" "hlab_cas_contains"
                  "hlab_cas_materialize_blob" "hlab_cas_error_free" "hlab_cas_blake3")
  #:run-srcs '())

(ocaml-test "host"
  #:executable 'restorable
  #:srcs '("tests/host_test.ml")
  #:c-stubs '()
  #:c-flags '()
  #:flags '()
  #:links '("sexp-lang:library" "build-lang:library" ":library" "build-rules-rust:library"
            "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl")
  #:wrap-symbols '()
  #:run-srcs (list "build.sexp" "tests/fixtures/ocaml-discovery.sexp.in"
                   "tests/vectors/workspace/foundation/vectors/build.sexp.in"
                   (glob "modules/*.sexp") (glob "tests/converted/**")
                   (glob "tests/repository-inputs/**")))
