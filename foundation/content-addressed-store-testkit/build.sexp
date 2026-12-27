(ns build
  {:project "content-addressed-store-testkit" :product "content-addressed-store"}
  (:require [build.core :refer [deftarget]]
            [build.rust :refer [rust-binary optimized-fields]]))

(deftarget ^{:export :public} tool
  (rust-binary
    (merge optimized-fields
      {:crate "cas_test_tool"
       :flags ["-Cpanic=abort"]
       :root "src/tool.rs"
       :srcs ["src/tool.rs"]
       :links ["content-addressed-store:lib"]
       :output "cas-test-tool"})))

(deftarget ownership
  (rust-binary
    (merge optimized-fields
      {:crate "cas_test_ownership"
       :flags ["-Cpanic=abort"]
       :root "src/ownership.rs"
       :srcs ["src/ownership.rs"]
       :links ["content-addressed-store:lib"]
       :output "ownership"})))
