(ns build.case.store-layout
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [includes? split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def archive "content-addressed-store:archive")

(deftest store-layout [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/pinned-toolchains e (k/start-case e "store-layout") ["rust"])
          _ (k/create-store e c)
          seed-key
          (step log "seed"
            (let [{:keys [run requests launches]} (k/build e c "seed" [] [archive] k/build-timeout-ms)
                  key (k/key-of run "executed" archive "compile")]
              (is (= 0 (get run :exit)) (str "seed: status 0: " (get run :stderr)))
              (is (and (some? key) (= [key] requests) (= 1 launches))
                  "seed: the archive is executed, with one request and one pinned launcher start")
              key))]
      (step log "cached"
        (let [{:keys [run requests launches]} (k/build e c "cached" [] [archive] k/build-timeout-ms)]
          (is (= 0 (get run :exit)) (str "cached: status 0: " (get run :stderr)))
          (is (and (= [["hit" archive "compile" seed-key]] (k/actions run))
                   (= [] requests) (= 0 launches))
              "cached: then a hit, with no request or launcher start")))
      (step log "broken"
        (k/box e ["rename" (str (get c :store) "/objects/blob") (str (get c :dir) "/removed-blob")])
        (let [{:keys [run requests out]} (k/build e c "broken" [] [archive] k/build-timeout-ms)
              stderr (get run :stderr)]
          (is (= 1 (get run :exit)) (str "broken: status 1: " stderr))
          (is (= [] requests) "broken: no request")
          (is (= "" (get run :stdout))
              "broken: standard output is empty: no hit is reported")
          (is (some (fn [line]
                      (and (starts-with? line "error execution open store: store directory ")
                           (includes? line "/objects/blob:")))
                    (split-lines stderr))
              (str "broken: a line of standard error starts with "
                   "`error execution open store: store directory ` and holds `/objects/blob:`: "
                   stderr))
          (is (contains? #{[[out "absent"]] [[out "directory"]]} (k/listing e [out]))
              "broken: nothing under its output"))))))
