(ns build.case.manifest-kind
  (:require [build.cases :refer [add-fixture box build build-timeout-ms create-store engine listing
                                 stand-in-toolchain start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(defn- absent? [e path]
  (= [[path "absent"]] (listing e [path])))

; A build file of this kind is refused by every command that reads the workspace. A pipe that the
; engine opened would hold it: the timeout of the command is what ends that fault.
(defn refused [e log kind make]
  (let [c (start-case e (str "manifest-" kind))
        bad (str (get c :ws) "/foundation/bad")
        manifest (str bad "/build.sexp")
        line (str "error graph " manifest ": build file is not a regular file")
        bundle (str (get c :dir) "/bad.bundle")
        actions (str (get c :dir) "/p1.actions")
        rejected (fn [command run]
                   (is (= 1 (get run :exit))
                       (str command ": status 1 for a " kind ": " (get run :stderr)))
                   (is (some (fn [of-run] (= line of-run)) (split-lines (get run :stderr)))
                       (str command ": standard error has the line `" line "`: "
                            (get run :stderr))))]
    (add-fixture e c "producer")
    (stand-in-toolchain e c [])
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (create-store e c)
    (box e ["mkdir" bad])
    (make manifest)
    (step log "evaluate"
      (rejected "evaluate"
                (engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws)
                             "--emit" bundle]
                        operation-timeout-ms))
      (is (absent? e bundle) "evaluate: bad.bundle is absent"))
    (step log "plan"
      (rejected "plan"
                (engine e c ["plan" "--config" (get c :config) "--workspace" (get c :ws)
                             "--scratch" (get c :scratch) "--emit-actions" actions "chain:other"]
                        operation-timeout-ms))
      (is (absent? e actions) "plan: p1.actions is absent"))
    (step log "affected"
      (rejected "affected"
                (engine e c ["affected" "--config" (get c :config) "--base" (get c :ws)
                             "--head" (get c :ws)]
                        operation-timeout-ms)))
    (step log "build"
      (let [built (build e c "b1" [] ["chain:other"] build-timeout-ms)]
        (rejected "build" (get built :run))
        (is (= [] (get built :requests)) "build: no request")))
    (is (absent? e (get c :launches)) "nothing started the launcher")))

(deftest symlink [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (refused e log "symlink"
             (fn [manifest] (box e ["link" "../chain/build.sexp" manifest])))))

(deftest directory [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (refused e log "directory" (fn [manifest] (box e ["mkdir" manifest])))))

(deftest fifo [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (refused e log "fifo" (fn [manifest] (box e ["fifo" manifest])))))
