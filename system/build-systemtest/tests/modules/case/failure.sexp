(ns build.case.failure
  (:require [build.cases :refer [actions add-fixture build build-timeout-ms create-store error-code
                                 key-of stand-in-toolchain start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [includes? split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["f:app" "f:good"])

; A build of the fixture failing in a case of its own, the plan of the launcher having the lines.
(defn build-failing [e name lines]
  (let [c (start-case e name)]
    (add-fixture e c "failing")
    (stand-in-toolchain e c lines)
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (create-store e c)
    (build e c "b" [] labels build-timeout-ms)))

(defn key-in [b verb label]
  (key-of (get b :run) verb label "compile"))

(defn skipped? [b]
  (contains? (into #{} (split-lines (get (get b :run) :stdout))) "skipped f:app"))

; The result lines of a trace, each as [key status].
(defn results [trace]
  (keep (fn [line]
          (when (starts-with? line "result ")
            (let [[_ key status] (split line " ")]
              [key status])))
        (split-lines trace)))

(deftest failing-tool [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "failing-tool"
      (let [b (build-failing e "failing" [])
            run (get b :run)
            bad (key-in b "failed" "f:bad")
            good (key-in b "executed" "f:good")]
        (is (= 1 (get run :exit)) (str "failing-tool: status 1: " (get run :stderr)))
        (is (= "execution" (error-code run))
            (str "failing-tool: an execution error: " (get run :stderr)))
        (is (some? bad) (str "failing-tool: f:bad failed: " (actions run)))
        (is (skipped? b) "failing-tool: the line skipped f:app")
        (is (some? good) (str "failing-tool: f:good executed: " (actions run)))
        (is (= [[bad "error"] [good "ok"]] (results (get b :trace)))
            (str "failing-tool: f:good executed after the failure and in the same process: "
                 "the result lines of the trace are that of f:bad, error, then that of f:good, ok"))))))

(deftest signalled-tool [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "signalled-tool"
      (let [b (build-failing e "signalled" ["when-argument --crate-name=f_bad"
                                            "say about to terminate"
                                            "signal SIGTERM"
                                            "end"])
            run (get b :run)
            errors (get run :stderr)]
        (is (= 1 (get run :exit)) (str "signalled-tool: status 1: " errors))
        (is (some? (key-in b "failed" "f:bad"))
            (str "signalled-tool: f:bad failed: " (actions run)))
        (is (skipped? b) "signalled-tool: skipped f:app")
        (is (some? (key-in b "executed" "f:good"))
            (str "signalled-tool: f:good executed: " (actions run)))
        (is (includes? errors "error execution f:bad: terminated by signal SIGTERM (15)\\n")
            (str "signalled-tool: standard error holds "
                 "error execution f:bad: terminated by signal SIGTERM (15)\\n: " errors))
        (is (includes? errors "\\nabout to terminate\\n")
            (str "signalled-tool: standard error holds \\nabout to terminate\\n: " errors))))))
