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
   :environments (host-environments seed-entries)})

(defscenario zig-fetch
  (assoc pins
         :namespace "bootstrap.zig-fetch"
         :tests ["inputs" "update-inputs" "fallback-and-isolation" "cache-reuse"
                 "all-urls-fail" "rejected-before-extraction" "interrupted-cache"]
         :environments (host-environments seed-entries)))

(defscenario zig-real
  (assoc pins
         :namespace "bootstrap.zig-real"
         :soft-deadline-ms 600000
         :tests ["pinned-release"]
         :environments (host-environments seed-entries)))

(defscenario rust-real
  (assoc pins
         :namespace "bootstrap.rust-real"
         :soft-deadline-ms 1800000
         :tests ["program-and-test"]
         :environments (host-environments seed-entries)))

(defscenario ocaml-real
  (assoc pins
         :namespace "bootstrap.ocaml-real"
         :soft-deadline-ms 1800000
         :tests ["program"]
         :environments (host-environments seed-entries)))

(defscenario rust-update
  (assoc pins
         :namespace "bootstrap.rust-update"
         :soft-deadline-ms 1800000
         :tests ["reproduce-pin"]
         :environments (host-environments seed-entries)))

(defscenario chain
  (assoc pins
         :namespace "bootstrap.chain"
         :soft-deadline-ms 5400000
         :tests ["engine-zero"]
         :environments (host-environments chain-entries)))
