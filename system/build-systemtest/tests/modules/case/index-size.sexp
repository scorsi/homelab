(ns build.case.index-size
  (:require [build.cases :refer [add-fixture box build build-command build-timeout-ms create-store
                                 entry-path held-to key-of launch-count program-build-ms
                                 stand-in-toolchain start-case together write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [includes?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["chain:other"])

; An entry of 256 MiB, and 384 MiB of addresses: room for the heap that the runtime of the engine
; reserves, and none for the entry.
(def oversized-bytes 268435456)
(def address-space-bytes 402653184)

(defn- refused [b name entry]
  (let [run (get b :run)]
    (is (= 1 (get run :exit)) (str name ": status 1: " (get run :stderr)))
    (is (includes? (get run :stderr) (str "error index-corrupt " entry ":"))
        (str name ": index-corrupt names the entry: " (get run :stderr)))
    (is (= [] (get b :requests)) (str name ": no request"))))

(deftest index-size [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "index-size")
          dir (get c :dir)
          valid (str dir "/valid")
          _ (add-fixture e c "producer")
          _ (stand-in-toolchain e c [])
          _ (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                               :namespaces :fixture :toolchain-root (get c :toolchain)})
          _ (create-store e c)
          entry (step log "seed"
                  (let [run (get (build e c "seed" [] labels build-timeout-ms) :run)]
                    (is (= 0 (get run :exit)) (str "seed: status 0: " (get run :stderr)))
                    (let [key (key-of run "executed" "chain:other" "compile")]
                      (is (some? key) "seed: chain:other executed")
                      (box e ["copy" (entry-path c key) valid])
                      (entry-path c key))))]
      (step log "oversized"
        (box e ["resize" entry (str oversized-bytes)])
        (let [before (launch-count e c)]
          (together e [["limit-address-space" address-space-bytes]
                       (into ["run" (str dir "/large") program-build-ms "--"]
                             (build-command c (get c :config) "large" [] labels))]
                    (+ program-build-ms operation-timeout-ms))
          (refused (held-to e c "large" before) "oversized" entry)))
      (step log "symlink"
        (box e ["remove" entry])
        (box e ["link" valid entry])
        (refused (build e c "symlink" [] labels build-timeout-ms) "symlink" entry)))))
