(ns build
  {:project "build-engine" :product "build"}
  (:require [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-test]]))

(def c-flags ["-O2" "-Wall" "-Wextra" "-Werror"])

(deftarget ^{:export :product} library
  (ocaml-library
    {:archive "build_engine"
     :c-stubs [(glob "src/*_stubs.c")]
     :c-flags c-flags
     :stdlib-libraries ["unix"]
     :srcs [(glob "src/*.ml") (glob "src/*.mli")]
     :flags []
     :links ["sexp-lang:library" "build-lang:library" "content-addressed-store:header"]}))

(deftarget boundary
  (ocaml-test
    {:executable :restorable
     :srcs ["tests/boundary.ml"]
     :c-stubs ["tests/ownership.c"]
     :c-flags c-flags
     :flags []
     :links ["sexp-lang:library" "build-lang:library" library "build-rules-rust:library"
             "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:header"
             "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]
     :wrap-symbols ["hlab_cas_abi_version" "hlab_cas_store_create" "hlab_cas_store_open"
                    "hlab_cas_store_close" "hlab_cas_hash_file" "hlab_cas_put_file"
                    "hlab_cas_contains" "hlab_cas_materialize_blob" "hlab_cas_error_free"
                    "hlab_cas_blake3"]
     :run-srcs ["tests/fixtures/ocaml-discovery.sexp.in" "tests/vectors/config.in"
                "tests/vectors/driver.sh" "tests/vectors/expected.tsv"
                "tests/vectors/launcher.sh" (glob "tests/vectors/workspace/**")
                (glob "modules/*.sexp") (glob "tests/repository-inputs/**")]}))

(deftarget native
  (ocaml-test
    {:executable :internal
     :srcs ["tests/native_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links ["sexp-lang:library" "build-lang:library" library "build-rules-rust:library"
             "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]
     :wrap-symbols []
     :run-srcs [(glob "tests/corpus/native/*.cases")]}))

(deftarget summary
  (ocaml-test
    {:executable :internal
     :srcs ["tests/summary_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links ["sexp-lang:library" "build-lang:library" library "build-rules-rust:library"
             "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]
     :wrap-symbols []
     :run-srcs []}))

(deftarget host
  (ocaml-test
    {:executable :restorable
     :srcs ["tests/host_test.ml"]
     :c-stubs []
     :c-flags []
     :flags []
     :links ["sexp-lang:library" "build-lang:library" library "build-rules-rust:library"
             "build-rules-ocaml:library" "build-rules-c:library" "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]
     :wrap-symbols []
     :run-srcs ["build.sexp" "tests/fixtures/ocaml-discovery.sexp.in"
                "tests/vectors/workspace/foundation/vectors/build.sexp.in"
                (glob "modules/*.sexp") (glob "tests/converted/**")
                (glob "tests/repository-inputs/**")]}))
