(ns build
  {:project "build-engine" :product "build"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.engine :refer [program-links toolchain-libraries]]
            [build.ocaml :refer [ocaml-library ocaml-test
                                 compile-flags library-fields test-fields]]
            [build.rust :refer [archive-link-flags]]))

(deftarget ^{:export :product} library
  (ocaml-library
    (merge library-fields
      {:archive "build_engine"
       :c-stubs [(glob "src/*_stubs.c")]
       :c-flags strict-flags
       :stdlib-libraries toolchain-libraries
       :links ["sexp-lang:library" "content-addressed-store:ocaml-binding"]})))

; The modules that the tests evaluate: those of this project and the copies of the others.
(def module-inputs
  [(glob "modules/*.sexp") (glob "tests/repository-inputs/**")])

(deftarget boundary
  (ocaml-test
    {:executable :restorable
     :srcs ["tests/boundary.ml"]
     :c-stubs ["tests/ownership.c"]
     :c-flags strict-flags
     :flags compile-flags
     :links (program-links library ["content-addressed-store:header"])
     :stdlib-libraries toolchain-libraries
     :c-link-flags archive-link-flags
     :wrap-symbols ["hlab_cas_abi_version" "hlab_cas_store_create" "hlab_cas_store_open"
                    "hlab_cas_store_close" "hlab_cas_hash_file" "hlab_cas_put_file"
                    "hlab_cas_contains" "hlab_cas_materialize_blob" "hlab_cas_error_free"
                    "hlab_cas_blake3" "hlab_cas_put_tree" "hlab_cas_put_node" "hlab_cas_read_node"
                    "hlab_cas_read_tree" "hlab_cas_tree_entries" "hlab_cas_tree_free"
                    "hlab_cas_closure" "hlab_cas_materialize_tree" "hlab_cas_bytes_data" "hlab_cas_bytes_free"
                    "caml_alloc_initialized_string"]
     :run-srcs (concat ["tests/fixtures/ocaml-discovery.sexp.in" "tests/vectors/config.in"
                        "tests/vectors/driver.sh" "tests/vectors/expected.tsv"
                        "tests/vectors/launcher.sh" (glob "tests/vectors/workspace/**")]
                       module-inputs)}))

(def engine-test-fields
  (merge test-fields
    {:links (program-links library [])
     :stdlib-libraries toolchain-libraries
     :c-link-flags archive-link-flags}))

(deftarget native
  (ocaml-test
    (merge engine-test-fields
      {:executable :internal
       :srcs ["tests/native_test.ml"]
       :run-srcs [(glob "tests/corpus/native/*.cases")]})))

(deftarget summary
  (ocaml-test
    (merge engine-test-fields
      {:executable :internal
       :srcs ["tests/summary_test.ml"]
       :run-srcs []})))

(deftarget host
  (ocaml-test
    (merge engine-test-fields
      {:executable :restorable
       :srcs ["tests/host_test.ml"]
       :run-srcs module-inputs})))
