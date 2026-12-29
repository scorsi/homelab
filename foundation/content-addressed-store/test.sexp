(ns test
  (:require [test.core :refer [defscenario]]))

(def process-fields
  {:runner "test-cli:runner"
   :backend "process"
   :grace-ms 5000
   :limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000}
   :runner-memory-bytes 268435456})

; Allow time for the separate opens of the store.
(def soft-deadline-ms 60000)
; Both callers start executables that open the store many times; end a hung one without measuring it.
(def executable-case-deadline-ms 240000)

(def store-tools
  [{:directory "store-tool" :target "content-addressed-store-testkit:tool"}
   {:directory "box" :target "test-testkit:box"}])

(defscenario corruption
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "content-addressed-store.corruption"
         :tests ["flipped-and-repaired" "dedup-rechecks" "explicit-quarantine"]
         :environments {"store" store-tools}))

(defscenario published-table
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "content-addressed-store.published-table"
         :tests ["published-table"]
         :environments
         {"store" (conj store-tools
                        {:directory "canonical" :target "content-addressed-store:canonical-table"})}))

(defscenario special-files
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "content-addressed-store.special-files"
         :tests ["rejects-character-device"]
         :environments {"store" store-tools}))

(defscenario source-replay
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "content-addressed-store.source-replay"
         :tests ["round-trip" "corruption-and-repair"]
         :environments
         {"store" (conj store-tools
                        {:directory "repo" :request :workspace
                         :projects ["content-addressed-store"] :entries [] :fixtures []})}))

(defscenario callers
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms executable-case-deadline-ms
         :namespace "content-addressed-store.callers"
         :tests ["c-caller" "ocaml-binding"]
         :environments
         {"store" (into store-tools
                        [{:directory "caller" :target "content-addressed-store:caller"}
                         {:directory "binding" :target "content-addressed-store:ocaml-binding-test"}])}))

(defscenario concurrency
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "content-addressed-store.concurrency"
         :tests ["competing-repairs" "overlapping-writers"]
         :environments {"store" store-tools}))

(defscenario crash
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "content-addressed-store.crash"
         :tests ["crash"]
         :environments {"store" store-tools}))
