(ns build
  {:project "content-addressed-store" :product "content-addressed-store"}
  (:require [build.core :refer [deftarget glob]]
            [build.files :refer [files]]
            [build.rust :refer [rust-library rust-staticlib rust-binary rust-test]]
            [build.c :refer [c-test]]))

(deftarget ^{:export :public} header
  (files
    {:kind :c-header
     :role "content_addressed_store"
     :srcs ["include/hlab-cas.h"]}))

(deftarget lib
  (rust-library
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "content_addressed_store"
     :flags ["-Cpanic=unwind"]
     :root "src/lib.rs"
     :srcs [(glob "src/*.rs")]
     :links []}))

(deftarget ^{:export :public} archive
  (rust-staticlib
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "content_addressed_store"
     :flags ["-Cpanic=unwind" "-Crelocation-model=pic"]
     :root "src/lib.rs"
     :srcs [(glob "src/*.rs")]
     :links []}))

(deftarget ^{:export :public} test-tool
  (rust-binary
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "cas_test_tool"
     :flags ["-Cpanic=abort"]
     :root "tests/tool.rs"
     :srcs ["tests/tool.rs"]
     :links [lib]
     :output "cas-test-tool"}))

(deftarget test
  (rust-test
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "0"
     :crate "content_addressed_store"
     :flags []
     :root "src/lib.rs"
     :srcs [(glob "src/*.rs") "tests/unit.rs" "tests/canonical.rs" "tests/import.rs"
            "tests/canonical.tsv" "tests/blake3-official.tsv"]
     :run-srcs []
     :links []}))

(deftarget caller
  (c-test
    {:srcs ["tests/caller.c"]
     :flags ["-O2" "-Wall" "-Wextra" "-Werror"]
     :links [header archive]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]}))
