(ns build.case.store-create
  (:require [build.cases :refer [add-fixture build build-timeout-ms engine error-code listing
                                 stand-in-toolchain start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(defn- lines-where [run wanted?]
  (filterv wanted? (split-lines (get run :stderr))))

(defn- has-line? [run line]
  (not (empty? (lines-where run (fn [l] (= l line))))))

(defn- has-line-starting? [run start]
  (not (empty? (lines-where run (fn [l] (starts-with? l start))))))

; store-create with each option of options, a vector of [name value].
(defn- create [e c options]
  (engine e c
          (into ["store-create"]
                (apply concat (for [[option value] options] [(str "--" option) value])))
          operation-timeout-ms))

(defn- verify [e c]
  (t/run e (assoc t/plain-fields
                  :arguments ["store-tool/cas-test-tool" "verify" (get c :store) "check"])
         operation-timeout-ms))

(defn- absent? [e path]
  (= [[path "absent"]] (listing e [path])))

(deftest store-create [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "store-create")
          store (get c :store)
          index (get c :index)
          whole [["store" store] ["layout-version" "1"] ["algorithm" "b3"] ["encoding" "none"]]
          changed (fn [option value]
                    (mapv (fn [[o v]] [o (if (= o option) value v)]) whole))]
      (add-fixture e c "producer")
      (stand-in-toolchain e c [])
      (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                         :namespaces :fixture :toolchain-root (get c :toolchain)})
      (step log "missing-store"
        (let [b (build e c "missing" [] ["chain:other"] build-timeout-ms)
              run (get b :run)]
          (is (= 1 (get run :exit))
              (str "a build without a store: status 1: " (get run :stderr)))
          (is (has-line-starting? run "error execution open store:")
              (str "a line of standard error starts with error execution open store: "
                   (get run :stderr)))
          (is (= [] (get b :requests)) "a build without a store: no request")
          (is (absent? e store) "neither the store nor the index was created: the store")
          (is (absent? e index) "neither the store nor the index was created: the index")))
      (step log "missing-option"
        (for [omitted ["store" "layout-version" "algorithm" "encoding"]]
          (let [run (create e c (filterv (fn [[o _]] (not (= o omitted))) whole))]
            (is (= 2 (get run :exit))
                (str "store-create without --" omitted ": status 2: " (get run :stderr)))
            (is (has-line? run (str "error usage missing --" omitted))
                (str "the line error usage missing --" omitted ": " (get run :stderr))))))
      (step log "refused"
        (let [relative-store (create e c (changed "store" "relative"))
              overflow (create e c (changed "layout-version" "4294967297"))
              unsupported (create e c (changed "layout-version" "2"))]
          (is (= 2 (get relative-store :exit))
              (str "a relative --store: status 2: " (get relative-store :stderr)))
          (is (= "usage" (error-code relative-store))
              (str "a relative --store: a usage error: " (get relative-store :stderr)))
          (is (= 2 (get overflow :exit))
              (str "--layout-version 4294967297: status 2: " (get overflow :stderr)))
          (is (= "usage" (error-code overflow))
              (str "--layout-version 4294967297: a usage error: " (get overflow :stderr)))
          (is (= 1 (get unsupported :exit))
              (str "--layout-version 2: status 1: " (get unsupported :stderr)))
          (is (has-line? unsupported
                         "error execution create store: unsupported store configuration")
              (str "the line error execution create store: unsupported store configuration: "
                   (get unsupported :stderr)))
          (is (absent? e store) "the store is absent after the three")))
      (step log "created"
        (let [run (create e c whole)]
          (is (= 0 (get run :exit)) (str "store-create, whole: status 0: " (get run :stderr)))
          (let [checked (verify e c)]
            (is (= 0 (get checked :exit))
                (str "the store's test tool verifies the instance: " (get checked :stderr)))))
        (let [run (create e c whole)]
          (is (= 1 (get run :exit))
              (str "store-create again: status 1: " (get run :stderr)))
          (is (has-line-starting? run "error execution create store:")
              (str "a line that starts with error execution create store: " (get run :stderr)))))
      (step log "first-build"
        (let [b (build e c "first" [] ["chain:other"] build-timeout-ms)
              run (get b :run)]
          (is (= 0 (get run :exit))
              (str "a build into the created store: status 0: " (get run :stderr)))
          (is (= 1 (count (get b :requests))) "a build into the created store: one request")
          (let [checked (verify e c)]
            (is (= 0 (get checked :exit))
                (str "the test tool verifies the instance again: " (get checked :stderr)))))))))
