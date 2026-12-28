(ns test
  (:require [test.core :refer [defscenario]]))

(def host-environments
  {"host" [{:directory "box" :target "test-testkit:box"}
           {:directory "repo" :request :workspace}
           {:path "host-config" :request :build-config}]})

(defscenario pins
  {:runner "test-cli:runner"
   :backend "process"
   :soft-deadline-ms 60000
   :grace-ms 5000
   :limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000}
   :runner-memory-bytes 268435456
   :namespace "bootstrap.pins"
   :tests ["new-key" "generations" "several-artifacts"]
   :environments host-environments})

(defscenario zig-fetch
  (assoc pins
         :namespace "bootstrap.zig-fetch"
         :tests ["inputs" "update-inputs" "fallback-and-isolation" "cache-reuse"
                 "all-urls-fail" "rejected-before-extraction" "interrupted-cache"]))

;; On demand (bootstrap/on-demand.labels): it needs git and ln on the configured PATH.
(defscenario gate-order
  (assoc pins
         :namespace "bootstrap.gate-order"
         :tests ["prerequisites" "order-and-arguments" "failure-before-the-suites"
                 "failure-from-the-suites" "refusals"]))
