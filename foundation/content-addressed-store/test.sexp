(ns test
  (:require [test.core :refer [defscenario]]))

(def runner "test-cli:runner")
(def backend "process")
; Allow time for the separate opens of the store.
(def soft-deadline-ms 60000)
; Both callers start executables that open the store many times; end a hung one without measuring it.
(def executable-case-deadline-ms 240000)
(def grace-ms 5000)
(def evaluation-limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000})
(def runner-memory-bytes 268435456)

(def store-tools
  [{:directory "store-tool" :target "content-addressed-store-testkit:tool"}
   {:directory "box" :target "test-testkit:box"}])

(defscenario corruption
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.corruption"
   :tests ["flipped-and-repaired" "dedup-rechecks" "explicit-quarantine"]
    :environments {"store" store-tools}})

(defscenario published-table
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.published-table"
   :tests ["published-table"]
    :environments
    {"store" (conj store-tools
                   {:directory "canonical" :target "content-addressed-store:canonical-table"})}})

(defscenario special-files
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.special-files"
   :tests ["rejects-character-device"]
    :environments {"store" store-tools}})

(defscenario source-replay
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.source-replay"
   :tests ["round-trip" "corruption-and-repair"]
    :environments
    {"store" (conj store-tools
                   {:directory "repo" :request :workspace
                    :projects ["content-addressed-store"] :entries [] :fixtures []})}})

(defscenario callers
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms executable-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.callers"
   :tests ["c-caller" "ocaml-binding"]
   :environments
    {"store" (into store-tools
                  [{:directory "caller" :target "content-addressed-store:caller"}
                   {:directory "binding" :target "content-addressed-store:ocaml-binding-test"}])}})

(defscenario concurrency
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.concurrency"
   :tests ["competing-repairs" "overlapping-writers"]
    :environments {"store" store-tools}})

(defscenario crash
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "content-addressed-store.crash"
   :tests ["crash"]
    :environments {"store" store-tools}})
