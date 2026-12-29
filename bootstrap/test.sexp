(ns test
  (:require [test.core :refer [defscenario]]))

(def seed-entries ["bootstrap"])

; The chain builds an engine and asks it to evaluate a workspace.
(def chain-entries
  [".gitignore" "AGENTS.md" "ORCHESTRATION.md" "README.md" "bootstrap" "foundation" "system"
   "third-party" "toolchains.sexp"])

(defn host-environments [entries]
  {"host" [{:directory "box" :target "test-testkit:box"}
           {:directory "repo" :request :workspace
            :projects [] :entries entries :fixtures []}
           {:path "host-config" :request :build-config}]})

(def process-fields
  {:runner "test-cli:runner"
   :backend "process"
   :grace-ms 5000
   :limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000}
   :runner-memory-bytes 268435456})

(defscenario pins
  (assoc process-fields
         :asked :by-name
         :soft-deadline-ms 60000
         :namespace "bootstrap.pins"
         :tests ["new-key" "generations" "several-artifacts"]
         :environments (host-environments seed-entries)))

(defscenario zig-fetch
  (assoc process-fields
         :asked :by-name
         :soft-deadline-ms 60000
         :namespace "bootstrap.zig-fetch"
         :tests ["inputs" "update-inputs" "fallback-and-isolation" "cache-reuse"
                 "all-urls-fail" "rejected-before-extraction" "interrupted-cache"]
         :environments (host-environments seed-entries)))

(defscenario zig-real
  (assoc process-fields
         :asked :by-name
         :soft-deadline-ms 600000
         :namespace "bootstrap.zig-real"
         :tests ["pinned-release"]
         :environments (host-environments seed-entries)))

(defscenario rust-real
  (assoc process-fields
         :asked :by-name
         :soft-deadline-ms 1800000
         :namespace "bootstrap.rust-real"
         :tests ["program-and-test"]
         :environments (host-environments seed-entries)))

(defscenario ocaml-real
  (assoc process-fields
         :asked :by-name
         :soft-deadline-ms 1800000
         :namespace "bootstrap.ocaml-real"
         :tests ["program"]
         :environments (host-environments seed-entries)))

(defscenario rust-update
  (assoc process-fields
         :asked :by-name
         :soft-deadline-ms 1800000
         :namespace "bootstrap.rust-update"
         :tests ["reproduce-pin"]
         :environments (host-environments seed-entries)))

(defscenario chain
  (assoc process-fields
         :asked :by-name
         :soft-deadline-ms 5400000
         :namespace "bootstrap.chain"
         :tests ["engine-zero"]
         :environments (host-environments chain-entries)))
