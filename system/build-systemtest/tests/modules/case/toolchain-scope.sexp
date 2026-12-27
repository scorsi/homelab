(ns build.case.toolchain-scope
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def missing-root "error toolchain c: missing toolchain-root configuration")

(deftest toolchain-scope [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/start-case e "toolchain-scope")
          labels ["chain:other" "p:control"]
          one ["chain:other"]]
      (k/add-fixture e c "producer")
      (k/add-fixture e c "toolchains")
      (k/stand-in-toolchain e c [])
      (k/write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                          :namespaces :fixture :toolchain-root (get c :toolchain)})
      (k/box e ["append" (str (get c :ws) "/toolchains.sexp")
                (replace-first (subs k/catalog (count "(toolchain-catalog 2)\n"))
                               "(toolchain rust " "(toolchain c ")
                "1"])
      (k/create-store e c)
      (step log "missing-root"
        (k/with-row "missing-root: each has status 1 and names the missing toolchain root"
          (fn []
            (let [built (k/build e c "missing-root" [] labels k/build-timeout-ms)
                  planned (k/plan e c "missing-root" [] labels operation-timeout-ms)]
              (is (= [1 1] [(get-in built [:run :exit]) (get-in planned [:run :exit])])
                  "missing-root: each has status 1")
              (is (= [missing-root missing-root]
                     [(k/diagnostic (get built :run)) (k/diagnostic (get planned :run))])
                  "missing-root: each has the line error toolchain c: missing toolchain-root configuration")
              (is (= [] (get built :requests)) "missing-root: the build makes no request")
              (is (not (k/present? e (get planned :actions))) "missing-root: missing-root.actions is absent")))))
      (step log "one-tool"
        (k/with-row "one-tool: a root is asked for the toolchains of what is covered, and no other"
          (fn []
            (let [planned (k/plan e c "one-tool" [] one operation-timeout-ms)
                  built (k/build e c "one-tool" [] one k/build-timeout-ms)
                  key (k/key-of (get planned :run) "action" "chain:other" "compile")]
              (is (= [0 0] [(get-in planned [:run :exit]) (get-in built [:run :exit])])
                  "one-tool: status 0, twice")
              (is (= 1 (count (get built :requests))) "one-tool: one request")
              (is (and (some? key) (= key (k/key-of (get built :run) "executed" "chain:other" "compile")))
                  "one-tool: the key of the plan is the key executed"))))))))
