(ns test
  (:require [test.core :refer [defscenario]]))

; The files of the root that every scenario had, and the layers. The seed is in none: the toolchain
; declaration and the pins have a content of their own.
(def workspace-entries
  [".gitignore" "AGENTS.md" "ORCHESTRATION.md" "README.md" "foundation" "system" "third-party"])

(defscenario host-parameters
  {:asked :with-workspace
   :runner "test-cli:runner"
   :backend "process"
   :soft-deadline-ms 60000
   :grace-ms 5000
   :limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000}
   :runner-memory-bytes 268435456
   :namespace "sexp-lang.host-parameters"
   :tests ["pure" "parameters" "one-parameter" "first-arglist" "vector-arglists"
           "vector-arglists-call" "false-test-marker" "kernel-only" "kernel-only-call"
           "not-a-function"]
   :environments {"host" [{:path "walk/test" :target "sexp-lang:lang-walk" :artifact "test"}
                          {:directory "box" :target "test-testkit:box"}
                          {:directory "repo" :request :workspace
                           :projects [] :entries workspace-entries :fixtures []}
                          {:directory "repo" :request :toolchains}]}})
