(ns build
  {:project "content-addressed-store" :product "content-addressed-store"}
  (:require [build.core :refer [deftarget glob]]
            [build.files :refer [files]]
            [build.rust :refer [rust-library rust-staticlib rust-binary rust-test
                                optimized-fields test-fields archive-link-flags]]
            [build.c :refer [c-test strict-flags]]
            [build.ocaml :refer [ocaml-library ocaml-test compile-flags library-fields]]))

(def crate
  {:crate "content_addressed_store"
   :root "src/lib.rs"
   :links []})

(def rust-srcs [(glob "src/*.rs")])

(deftarget ^{:export :public} header
  (files
    {:kind :c-header
     :role "content_addressed_store"
     :srcs ["include/hlab-cas.h"]}))

(deftarget lib
  (rust-library
    (merge optimized-fields crate
      {:flags ["-Cpanic=unwind"]
       :srcs rust-srcs})))

(deftarget ^{:export :public} archive
  (rust-staticlib
    (merge optimized-fields crate
      {:flags ["-Cpanic=unwind" "-Crelocation-model=pic"]
       :srcs rust-srcs})))

; The binding of the C ABI for the OCaml consumers, the one part of this project that is not
; Rust: its sources are in ocaml/.
(deftarget ^{:export :public} ocaml-binding
  (ocaml-library
    (merge library-fields
      {:archive "content_addressed_store_ocaml"
       :srcs [(glob "ocaml/*.ml") (glob "ocaml/*.mli")]
       :c-stubs [(glob "ocaml/*_stubs.c")]
       :c-flags strict-flags
       :stdlib-libraries []
       :links [header]})))

(deftarget ^{:export :public} test-tool
  (rust-binary
    (merge optimized-fields
      {:crate "cas_test_tool"
       :flags ["-Cpanic=abort"]
       :root "tests/tool.rs"
       :srcs ["tests/tool.rs"]
       :links [lib]
       :output "cas-test-tool"})))

(deftarget test
  (rust-test
    (merge test-fields crate
      {:srcs (concat rust-srcs
                     ["tests/unit.rs" "tests/canonical.rs" "tests/import.rs"
                      "tests/canonical.tsv" "tests/blake3-official.tsv"])
       :run-srcs []})))

(deftarget caller
  (c-test
    {:srcs ["tests/caller.c"]
     :flags strict-flags
     :links [header archive]
     :c-link-flags archive-link-flags}))

(deftarget ocaml-binding-test
  (ocaml-test
    {:executable :restorable
     :srcs ["tests/binding.ml"]
     :c-stubs ["tests/ownership.c"]
     :c-flags strict-flags
     :flags compile-flags
     :links [ocaml-binding header archive]
     :stdlib-libraries ["unix"]
     :c-link-flags archive-link-flags
     :wrap-symbols ["hlab_cas_abi_version" "hlab_cas_store_create" "hlab_cas_store_open"
                    "hlab_cas_store_close" "hlab_cas_hash_file" "hlab_cas_put_file"
                    "hlab_cas_materialize_blob" "hlab_cas_error_free" "hlab_cas_blake3"
                    "hlab_cas_put_tree" "hlab_cas_put_node" "hlab_cas_read_node"
                    "hlab_cas_read_tree" "hlab_cas_tree_entries" "hlab_cas_tree_free"
                    "hlab_cas_closure" "hlab_cas_materialize_tree" "hlab_cas_bytes_data"
                    "hlab_cas_bytes_free" "caml_alloc_initialized_string"]
     :run-srcs []}))
