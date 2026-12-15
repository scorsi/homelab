(build-language 2)
(project "build-engine" #:product "build")
(alias "library" #:target ":library")
(alias "platform-stubs" #:target ":platform-stubs")
(alias "store-stubs" #:target ":store-stubs")

(define target-platform "x86_64-unknown-linux-gnu")
(define c-flags '("-O2" "-Wall" "-Wextra" "-Werror"))

(ocaml-library "library"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform target-platform
  #:archive "build_engine"
  #:stdlib-libraries '("unix")
  #:srcs (list (glob "src/*.ml*"))
  #:flags '()
  #:links '("build-lang:library"))

(c-object "platform-stubs"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform target-platform
  #:srcs '("native/platform_stubs.c")
  #:flags c-flags
  #:links '())

(c-object "store-stubs"
  #:visibility 'product
  #:toolchain 'ocaml
  #:platform target-platform
  #:srcs '("native/store_stubs.c")
  #:flags c-flags
  #:links '("content-addressed-store:header"))

(c-object "ownership"
  #:visibility 'project
  #:toolchain 'ocaml
  #:platform target-platform
  #:srcs '("tests/ownership.c")
  #:flags c-flags
  #:links '("content-addressed-store:header"))

(ocaml-test "boundary"
  #:visibility 'project
  #:toolchain 'ocaml
  #:platform target-platform
  #:executable 'restorable
  #:srcs '("tests/boundary.ml")
  #:flags '()
  #:links '("build-lang:library" ":library" "build-rules-rust:library" "build-rules-ocaml:library"
            ":platform-stubs" ":store-stubs" ":ownership" "content-addressed-store:archive")
  #:stdlib-libraries '("unix")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl")
  #:wrap-symbols '("hlab_cas_abi_version" "hlab_cas_store_create" "hlab_cas_store_open" "hlab_cas_store_close"
                  "hlab_cas_hash_file" "hlab_cas_put_file" "hlab_cas_contains"
                  "hlab_cas_materialize_blob" "hlab_cas_error_free" "hlab_cas_blake3")
  #:run-srcs (list "tests/fixtures/ocaml-discovery.sexp.in" "tests/vectors/config.in"
                   "tests/vectors/driver.sh" "tests/vectors/expected.tsv" "tests/vectors/launcher.sh"
                   (glob "tests/vectors/workspace/**")))
