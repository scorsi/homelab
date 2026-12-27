(ns test
  (:require [test.core :refer [defscenario]]))

(def runner "test-cli:runner")
(def backend "process")
; Allow time for the workspace copy and the separate opens of the store.
(def soft-deadline-ms 60000)
(def grace-ms 5000)
(def evaluation-limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000})
(def runner-memory-bytes 268435456)

(def store-environments
  {"store" [{:directory "store-tool" :target "content-addressed-store-testkit:tool"}
            {:directory "box" :target "test-testkit:box"}
            {:directory "repo" :request :workspace}]})

(defscenario corruption
  {:runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.corruption"
   :tests ["flipped-and-repaired" "dedup-rechecks" "explicit-quarantine"]
   :environments store-environments})

(defscenario published-table
  {:runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.published-table"
   :tests ["published-table"]
   :environments store-environments})
