(ns build.case.blocked-report
  (:require [build.cases :refer [add-fixture build-command create-store engine entry-path
                                 error-code held-to key-of launch-count listing
                                 start-case together waiting-toolchain write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["chain:other"])
(def barrier-ms 45000)

(defn- prepare [e name]
  (let [c (start-case e name)]
    (add-fixture e c "producer")
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (waiting-toolchain e c)
    (create-store e c)
    c))

(defn- plan-key [e c]
  (let [run (engine e c
                    (into ["plan" "--config" (get c :waiting-config) "--workspace" (get c :ws)
                           "--scratch" (get c :scratch)
                           "--emit-actions" (str (get c :dir) "/plan.actions")] labels)
                    operation-timeout-ms)]
    (is (= 0 (get run :exit)) (str "the plan exited with status 0: " (get run :stderr)))
    (let [key (key-of run "action" "chain:other" "compile")
          planned (filterv (fn [line] (starts-with? line "action chain:other "))
                           (split-lines (get run :stdout)))]
      (is (and (= 1 (count planned)) (some? key) (not= "" key))
          (str "the plan gave K, one key for the compile of chain:other, before any build: "
               (get run :stdout)))
      key)))

(defn- blocked-build [e c key report?]
  (let [dir (get c :dir)
        name (str dir "/b1")
        entry (entry-path c key)
        release ["write" (str dir "/release") ""]
        edit [["list" entry]
              ["append" (str (get c :ws) "/foundation/chain/other.rs")
               "\n// edited with stdout full\n" "1"]]
        before (launch-count e c)
        box-run (together e
                  (into [(into ["start-blocked" name "--"]
                               (build-command c (get c :waiting-config) "b1" [] labels))
                         ["await-file" (str dir "/ready") barrier-ms]]
                        (concat (if report?
                                  (into [release ["await-blocked" name barrier-ms]] edit)
                                  (conj edit release))
                                [["drain" name] ["wait" name barrier-ms]]))
                  (+ (* 3 barrier-ms) operation-timeout-ms))
        b (held-to e c "b1" before)
        run (get b :run)
        out (get b :out)]
    (is (= 1 (get run :exit)) (str "b1: status 1: " (get run :stderr)))
    (is (= "inputs-changed" (error-code run)) (str "b1: inputs-changed: " (get run :stderr)))
    (is (= [key] (get b :requests)) "b1: K requested")
    (is (contains? #{[[out "absent"]] [[out "directory"]]} (listing e [out]))
        "b1: nothing under the output")
    {:at-edit (get box-run :stdout) :run run}))

(deftest before [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "before")
          key (step log "plan" (plan-key e c))
          entry (entry-path c key)
          tmp (str (get c :index) "/tmp")]
      (step log "before"
        (let [b (blocked-build e c key false)]
          (is (= (str entry " absent\n") (get b :at-edit)) "before: the entry was absent at the edit")
          (is (= key (key-of (get b :run) "rejected" "chain:other" "compile"))
              "before: chain:other rejected")
          (is (= [[entry "absent"]] (listing e [entry])) "before: the entry is absent after")
          (is (= [[tmp "directory"]] (listing e [tmp]))
              "before: DIR/index/tmp is empty; a change before the commit leaves nothing"))))))

(deftest report [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "report")
          key (step log "plan" (plan-key e c))
          entry (entry-path c key)]
      (step log "report"
        (let [b (blocked-build e c key true)
              [[_ kind]] (listing e [entry])]
          (is (starts-with? (get b :at-edit) (str entry " file "))
              "report: the entry was a file at the edit; the engine commits before it reports")
          (is (= key (key-of (get b :run) "executed" "chain:other" "compile"))
              "report: chain:other executed is in the report that was drained")
          (is (starts-with? kind "file ") "report: the entry is still a file"))))))
