(ns build.case.live
  (:require [build.cases :refer [add-fixture build build-timeout-ms create-store error-code
                                 key-of listing stand-in-toolchain start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["chain:app" "chain:other"])

; The lines give the plan of the launcher something to do, from the case.
(defn- prepare [e name lines]
  (let [c (start-case e name)]
    (add-fixture e c "producer")
    (stand-in-toolchain e c (lines c))
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (create-store e c)
    c))

; The key under which the build b1 rejected its attempt of chain:gen.
(defn- rejected-key [e b code]
  (let [run (get b :run)
        key (key-of run "rejected" "chain:gen" "compile")
        out (get b :out)]
    (is (= 1 (get run :exit)) (str "b1: status 1: " (get run :stderr)))
    (is (= code (error-code run)) (str "b1: " code ": " (get run :stderr)))
    (is (some? key) (str "b1: chain:gen rejected: " (get run :stdout)))
    (is (contains? #{[[out "absent"]] [[out "directory"]]} (listing e [out]))
        "b1: a rejected build leaves nothing under its output, an empty directory included")
    key))

(defn- check-retry [b key]
  (is (= 0 (get (get b :run) :exit)) (str "b2: status 0: " (get (get b :run) :stderr)))
  (is (some (fn [requested] (= key requested)) (get b :requests))
      "b2: the rejected key is requested: a rejected attempt is not published"))

; The reference that ends the one line of the report that rejects.
(defn- rejected-reference [run]
  (let [lines (filterv (fn [line] (= "rejected" (first (split line " " 2))))
                       (split-lines (get run :stdout)))
        words (split (or (first lines) "") " ")]
    (is (= [1 6] [(count lines) (count words)]) "b1: one rejected line, with one output")
    (last words)))

(deftest changed-during [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "live"
                     (fn [c]
                       [(str "once " (get c :dir) "/mutated")
                        (str "append " (get c :ws) "/foundation/chain/main.rs // changed")
                        "end"]))
          key (step log "b1"
                (let [b (build e c "b1" [] labels build-timeout-ms)
                      run (get b :run)
                      key (rejected-key e b "inputs-changed")]
                  (is (nil? (key-of run "executed" "chain:gen" "compile"))
                      "b1: chain:gen is not executed")
                  (let [kept (t/run e (assoc t/plain-fields
                                        :arguments ["store-tool/cas-test-tool" "read"
                                                    (get c :store) (rejected-reference run)])
                                    operation-timeout-ms)]
                    (is (= 0 (get kept :exit))
                        (str "b1: the output of the rejected attempt is in the store: "
                             (get kept :stderr)))
                    (is (pos? (get kept :stdout-bytes))
                        "b1: the output of the rejected attempt is not empty"))
                  key))]
      (step log "b2"
        (check-retry (build e c "b2" [] labels build-timeout-ms) key)))))

(deftest coverage-lost [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "coverage" (fn [_] []))
          key (step log "b1"
                (rejected-key e (build e c "b1" ["--test-fault" "watch-loss-after-request=1"] labels
                                     build-timeout-ms)
                              "watch-coverage-lost"))]
      (step log "b2"
        (check-retry (build e c "b2" [] labels build-timeout-ms) key)))))
