(ns package.case.work-directory
  (:require [package.cases :refer [box candidate candidate-arguments create-store for-row listing
                                   operation-timeout-ms refused-before-writing root small-workspace
                                   start-case traced write-configs]]
            [sexp-lang.string :refer [split starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def unused-engine "/unused-engine")

(defn- prepare [e name]
  (let [c (start-case e name)
        occupied (str (get c :scratch) "/occupied")
        alias (str (get c :dir) "/work-alias")]
    (create-store e c)
    (write-configs e c)
    (box e ["mkdir" (str (get c :index) "/entries") occupied ";" "link" occupied alias])
    c))

(defn- protect [e c tag work option protected row]
  (refused-before-writing e c tag (candidate-arguments c unused-engine "r1" work ["build-cli:hlab-build"])
                          2 (str "error usage --work " work " is inside --" option " " protected "\n") row))

(deftest protected [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "protected")
          ws (str (root e) "/repo")
          store (get c :store)
          index (get c :index)
          scratch (get c :scratch)
          trace (get c :trace)
          commands (for [[option protected inside] [["workspace" ws (str ws "/system")]
                                                    ["store" store (str store "/objects")]
                                                    ["index" index (str index "/entries")]
                                                    ["scratch" scratch (str (get c :dir) "/work-alias")]]
                         [kind work] [["equal" protected] ["inside" inside]]]
                     [(str option "-" kind) work option protected])]
      (is (= 8 (count commands)) "eight protected work-directory commands")
      (for [[tag work option protected] commands]
        (step log tag
          (protect e c tag work option protected "the judge of writes counts no call")
          (is (= [[trace "absent"]]
                 (for-row "the trace of the case is not there" (fn [] (listing e [trace]))))
              "the trace of the case is not there")))
      (step log "control"
        (let [row "the verdict of a refusal with a write names the call"
              written (for-row row
                        (fn [] (traced e c "control" ["box/box" "write" (str (get c :dir) "/x") "x"]
                                       operation-timeout-ms)))
              stderr (str "error usage --work " ws " is inside --workspace " ws "\n")
              refusal (assoc written :run {:exit 2 :stderr stderr})
              failure (is (thrown? :test/failure (refused-before-writing refusal 2 stderr row)) row)]
          (is (= [[] (get written :calls)]
                 (mapv (fn [key] (get (ex-data failure) key)) [:expected :actual]))
              row))))))

(deftest first-option [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "first")
          store (get c :store)
          objects (str store "/objects")
          index (get c :index)
          row "where the work directory is inside two, the first option is named"]
      (step log "store before index"
        (protect e (assoc c :index objects) "store-first" objects "store" store row))
      (step log "index before scratch"
        (protect e (assoc c :scratch index) "index-first" (str index "/entries") "index" index row)))))

(deftest holds-all [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (small-workspace e (prepare e "holds-all"))
          dir (get c :dir)
          prefix (str dir "/")
          row "a work directory may hold the four; only its private directory is written"
          labels ["fixture:witness"]]
      (box e ["write" (str (get c :ws) "/system/fixture/package.sexp")
              (str "(ns package (:require [package.core :refer [defpackage]]))\n"
                   "(defpackage witness {:build [] :commands [] :requires []})\n")])
      (step log row
        (let [private-run (for-row row (fn [] (candidate e c unused-engine [] labels operation-timeout-ms)))
              held-run (for-row row (fn [] (candidate e c unused-engine ["--work" dir] labels
                                                     operation-timeout-ms)))]
          (is (= 0 (get private-run :exit)) (str row ": PRIVATE: " (get private-run :stderr)))
          (is (= 0 (get held-run :exit)) (str row ": DIR: " (get held-run :stderr)))
          (is (and (string? (get private-run :stdout))
                   (= (get private-run :stdout) (get held-run :stdout)))
              (str row ": the same standard output"))
          (let [entries (for-row row (fn [] (listing e [dir])))
                names (for [[path _] (rest entries)]
                        (first (split (subs path (count prefix)) "/" 2)))]
            (is (not-any? (fn [name] (starts-with? name "hlab-package.")) names)
                row)))))))
