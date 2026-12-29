(ns test
  (:require [test.core :refer [defscenario]]))

(def runner "test-cli:runner")
(def backend "process")
; Allow time for the workspace copy and the separate opens of the store.
(def soft-deadline-ms 60000)
; Both callers start executables that open the store many times; end a hung one without measuring it.
(def executable-case-deadline-ms 240000)
(def grace-ms 5000)
(def evaluation-limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000})
(def runner-memory-bytes 268435456)

; The files of the root that every scenario had, and the layers. The seed is in none: the toolchain
; declaration and the pins have a content of their own.
(def workspace-entries
  [".gitignore" "AGENTS.md" "ORCHESTRATION.md" "README.md" "foundation" "system" "third-party"])

(def store-environments
  {"store" [{:directory "store-tool" :target "content-addressed-store-testkit:tool"}
            {:directory "box" :target "test-testkit:box"}
            {:directory "repo" :request :workspace
             :projects [] :entries workspace-entries :fixtures []}
            {:directory "repo" :request :toolchains}]})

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
   :environments store-environments})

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
   :environments store-environments})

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
   :environments store-environments})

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
   :environments store-environments})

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
   {"store" (into (get store-environments "store")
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
   :environments store-environments})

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
   :environments store-environments})
