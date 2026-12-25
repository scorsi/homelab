(ns build.case.crash
  (:require [build.cases :refer [add-fixture build build-timeout-ms create-store engine inspector
                                 key-of relative reproduce stand-in-toolchain start-case
                                 write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def library "libchain_other.a")

; A build of chain:other whose engine is killed after the step of the publication of an index entry:
; the next build is a hit when the entry was committed, a new execution otherwise.
(defn- killed-after [e log point committed?]
  (let [c (start-case e point)
        trace (str (get c :traces) "/b1.trace")]
    (add-fixture e c "producer")
    (stand-in-toolchain e c [])
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (create-store e c)
    (step log "killed"
      (let [run (engine e c
                        ["build" "--config" (get c :config) "--workspace" (get c :ws)
                         "--store" (get c :store) "--index" (get c :index)
                         "--scratch" (get c :scratch) "--trace" trace
                         "--out" (str (get c :dir) "/b1.out")
                         "--test-fault" (str "index-kill=" point ":1") "chain:other"]
                        build-timeout-ms)]
        (is (= {:exit nil :signal 9} {:exit (get run :exit) :signal (get run :signal)})
            (str "killed after " point ": the command was ended by SIGKILL: exit " (get run :exit)
                 ", signal " (get run :signal) ": " (get run :stderr)))
        (is (= 1 (count (filterv (fn [line] (starts-with? line "request "))
                                 (split-lines (t/read-file e (relative c trace)
                                                           operation-timeout-ms)))))
            (str "killed after " point ": the trace has one request"))
        (is (= "" (get run :stdout))
            (str "killed after " point ": standard output is empty: nothing is reported before "
                 "the directories are synced"))))
    (step log "next"
      (let [b (build e c "b2" [] ["chain:other"] build-timeout-ms)
            run (get b :run)
            _ (is (= 0 (get run :exit))
                  (str "after " point ": status 0: " (get run :stderr)))
            independent (reproduce e c :uncounted (str (get c :ws) "/foundation/chain")
                                   ["other.rs"]
                                   ["--edition=2024" "--crate-name=chain_other"
                                    "--crate-type=staticlib" "--target=x86_64-unknown-linux-gnu"
                                    "-Copt-level=2" "other.rs" "-o" (str "../out/" library)])]
        (is (= 0 (get independent :exit))
            (str "after " point ": the independent compilation succeeds: "
                 (get independent :stderr)))
        (is (= "same\n"
               (get (inspector e ["same" (str (get b :out) "/chain/other/" library)
                                  (str (get c :scratch) "/action/out/" library)])
                    :stdout))
            (str "after " point ": the library has the bytes of the independent one"))
        (if committed?
          (is (some? (key-of run "hit" "chain:other" "compile"))
              (str "after " point ": chain:other is hit: the rename is the commit point"))
          (is (some? (key-of run "executed" "chain:other" "compile"))
              (str "after " point ": chain:other is executed: the rename is the commit point")))))))

(deftest written [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (killed-after e log "written" false)))

(deftest synced [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (killed-after e log "synced" false)))

(deftest renamed [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (killed-after e log "renamed" true)))
