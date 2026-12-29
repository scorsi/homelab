(ns test
  (:require [test.core :refer [defscenario]]))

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
                           {:path "case/modules/core.sexp" :target "sexp-lang:library-modules" :artifact "core.sexp"}
                           {:path "case/modules/test.sexp" :target "sexp-lang:library-modules" :artifact "test.sexp"}
                           {:path "case/modules/walk.sexp" :target "sexp-lang:library-modules" :artifact "walk.sexp"}
                           {:directory "repo" :request :workspace
                            :projects [] :entries [] :fixtures ["host-parameters"]}]}})
