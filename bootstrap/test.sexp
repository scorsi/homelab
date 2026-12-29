(ns test
  (:require [test.core :refer [defscenario]]))

; What a scenario about the seed is given: the seed itself, the toolchain declaration, and the rest
; of the workspace. It is asked by name alone.
(def workspace-entries
  [".gitignore" "AGENTS.md" "ORCHESTRATION.md" "README.md" "bootstrap" "foundation" "system"
   "third-party" "toolchains.sexp"])

(def host-environments
  {"host" [{:directory "box" :target "test-testkit:box"}
           {:directory "repo" :request :workspace
            :projects [] :entries workspace-entries :fixtures []}
           {:path "host-config" :request :build-config}]})

(defscenario pins
  {:asked :by-name
   :runner "test-cli:runner"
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

(defscenario zig-real
  (assoc pins
         :namespace "bootstrap.zig-real"
         :soft-deadline-ms 600000
         :tests ["pinned-release"]))

(defscenario rust-real
  (assoc pins
         :namespace "bootstrap.rust-real"
         :soft-deadline-ms 1800000
         :tests ["program-and-test"]))

(defscenario ocaml-real
  (assoc pins
         :namespace "bootstrap.ocaml-real"
         :soft-deadline-ms 1800000
         :tests ["program"]))

(defscenario rust-update
  (assoc pins
         :namespace "bootstrap.rust-update"
         :soft-deadline-ms 1800000
         :tests ["reproduce-pin"]))

(defscenario chain
  (assoc pins
         :namespace "bootstrap.chain"
         :soft-deadline-ms 5400000
         :tests ["engine-zero"]))
