(ns build
  {:project "content-addressed-store-testkit" :product "content-addressed-store"}
  (:require [build.core :refer [deftarget glob]]
            [build.rust :refer [rust-binary rust-test optimized-fields test-fields]]))

(deftarget ^{:export :public} tool
  (rust-binary
    (merge optimized-fields
      {:crate "cas_test_tool"
       :flags ["-Cpanic=abort"]
       :root "src/tool.rs"
       :srcs ["src/tool.rs"]
       :links ["content-addressed-store:lib"]
       :output "cas-test-tool"})))

; The store by processes. The test program is the tool too, when it starts itself again.
(deftarget process
  (rust-test
    (merge test-fields
      {:crate "cas_process_test"
       :root "tests/process.rs"
       :srcs ["tests/process.rs" "src/tool.rs" (glob "tests/fixtures/tree/**")]
       :links ["content-addressed-store:lib"]
       :run-srcs []})))
