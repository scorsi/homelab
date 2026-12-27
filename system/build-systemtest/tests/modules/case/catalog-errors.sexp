(ns build.case.catalog-errors
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? replace-first split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def label "chain:other")
(def native-target "x86_64-unknown-linux-gnu")
(def other-target "another-target")
(def pin-path "bootstrap/pins/sample/archive.sha256")

(defn- setup [e name]
  (let [c (k/start-case e name)]
    (k/add-fixture e c "producer")
    (k/stand-in-toolchain e c [])
    (k/write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                        :namespaces :fixture :toolchain-root (get c :toolchain)})
    c))

(defn- catalog-path [c] (str (get c :ws) "/toolchains.sexp"))

(defn- change-catalog [e c before after]
  (let [edited (replace-first k/catalog before after)]
    (is (not= k/catalog edited) (str "the catalog contains " before))
    (k/box e ["write" (catalog-path c) edited])))

(def problems
  [["missing" "(location bound) " "" ": missing field location"]
   ["unknown" "(uses)" "(uses) (extra)" ": unknown field extra"]
   ["duplicate" "(uses)" "(uses) (uses)" ": duplicate field uses"]
   ["escape" "(file \"link\")" "(file \"../link\")" ": expected a relative path without empty, '.' or '..' components"]
   ["tree" "(file \"link\")" "(tree \"link\")" ": expected (file PATH)"]
   ["overlap" "(file \"link\")" "(file \"link\") (file \"link/child\")" ": overlapping members link and link/child"]
   ["missing-member" "(file \"link\")" "(file \"missing\")" "/missing: No such file or directory"]
   ["symlink" :alias "link" "/alias: expected a regular glue file"]
   ["directory" :alias "mkdir" "/alias: expected a regular glue file"]
   ["special" :alias "fifo" "/alias: expected a regular glue file"]
   ["pin" "(pins)" "(pins (pin \"bootstrap/pins/sample/archive.sha256\" \"snapshot\"))" :pin]
   ["launcher" :mode nil "launcher: launcher is not executable"]
   ["target" (str " (target \"" native-target "\")") "" ": missing field target"]])

(defn- prepare [e c problem before after]
  (let [tc (get c :toolchain)
        alias (str tc "/alias")]
    (case before
      :alias
      (do (k/box e (if (= "link" after) ["link" "link" alias] [after alias]))
          (change-catalog e c "(file \"link\")" "(file \"link\") (file \"alias\")"))
      :mode (k/box e ["mode" "0600" (str tc "/launcher")])
      (do (when (= "pin" problem)
            (let [pin-dir (str (get c :ws) "/bootstrap/pins/sample")
                  digits (apply str (repeat 63 "0"))
                  tail "  archive.tar.xz\n"]
              (k/box e ["mkdir" pin-dir])
              (k/box e ["write" (str pin-dir "/archive.sha256") (str digits "0" tail)])
              (k/box e ["write" (str tc "/snapshot") (str digits "1" tail)])))
          (change-catalog e c before after)))))

(defn- restore [e c problem change]
  (let [tc (get c :toolchain)]
    (cond
      (= change :alias) (k/box e ["remove" (str tc "/alias")])
      (= change :mode) (k/box e ["mode" "0700" (str tc "/launcher")])
      (= problem "pin") (k/box e ["remove" (str tc "/snapshot") (str (get c :ws) "/bootstrap")]))
    (k/box e ["write" (catalog-path c) k/catalog])))

(defn- diagnostic-matches? [line suffix]
  (and (starts-with? line "error toolchain ") (ends-with? line suffix)))

(defn- reject [e c [problem before after expected]]
  (let [suffix (if (= expected :pin)
                 (str (get c :toolchain) "/snapshot: pin snapshot mismatch against " (get c :ws) "/" pin-path)
                 expected)]
    (prepare e c problem before after)
    (let [{:keys [run requests]} (k/build e c problem [] [label] k/build-timeout-ms)
          line (k/diagnostic run)]
      (is (= 1 (get run :exit)) (str problem ": status 1: " line))
      (is (empty? requests) (str problem ": no request"))
      (is (diagnostic-matches? line suffix)
          (str problem ": the diagnostic starts with error toolchain and ends with " suffix "; observed " line))
      (restore e c problem before)
      [problem line])))

(deftest refused [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "missing: prepare the stand-in and the fixture"
              (fn [] (let [c (setup e "catalog-refused")]
                       (k/create-store e c)
                       c)))
          diagnostics (into {} (for [[problem _ _ _ :as row] problems]
                                 (step log problem
                                   (k/with-row (str problem ": status 1; no request; the diagnostic ends with the text of the row")
                                     (fn [] (reject e c row))))))]
      (is (= 13 (count diagnostics)) "refused: thirteen distinct problems were checked")
      (step log "control"
        (is (not (diagnostic-matches? (get diagnostics "unknown") (last (first problems))))
            "control: the match of the row missing does not take the diagnostic of unknown")))))

(defn- plan [e c tag]
  (k/plan e c tag [] [label] operation-timeout-ms))

(defn- planned-actions [plan]
  (vec (for [line (split-lines (get-in plan [:run :stdout]))
             :let [[verb target action key] (split line " " 5)]
             :when (= [verb target] ["action" label])]
         [action key])))

(defn- inspect [e planned]
  (let [path (str (get planned :actions) "/chain/other/compile.action")]
    (split-lines (get (k/inspector e ["action" path]) :stdout))))

(defn- platform-and-argument? [lines target]
  (let [platforms (filterv (fn [line] (starts-with? line "platform ")) lines)
        literal (pr-str (str "--target=" target))
        arguments
        (vec (for [line lines
                   :let [[record step field arg kind atom value] (split line " " 7)]
                   :when (= [record field kind atom value] ["step" "arg" "atom" "literal" literal])]
               [step arg]))]
    (and (= [(str "platform " (pr-str target))] platforms)
         (= 1 (count arguments))
         (let [[step arg] (first arguments)]
           (some (fn [line] (= (str "step " step " arg " arg " atoms 1") line)) lines)))))

(deftest platform [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "a target of the catalog needs no field of a build file"
          [before after]
          (step log "platform"
            (k/with-row row
              (fn []
                (let [c (setup e "catalog-platform")
                      before (plan e c "platform-before")]
                  (change-catalog e c native-target other-target)
                  (let [after (plan e c "platform-after")]
                    (is (= 0 (get-in after [:run :exit])) (str row ": " (get-in after [:run :stderr])))
                    [before after])))))]
      (step log "key"
        (k/with-row "it is part of the key"
          (fn []
            (let [old (planned-actions before)
                  new (planned-actions after)]
              (is (and (= 0 (get-in before [:run :exit]))
                       (= [["compile"] ["compile"]] [(mapv first old) (mapv first new)])
                       (every? some? [(second (first old)) (second (first new))])
                       (not= old new))
                  "it is part of the key: each plan gives one key for chain:other, and the two differ")))))
      (step log "action"
        (k/with-row "it is the platform of the action, and an argument of the compiler"
          (fn []
            (is (platform-and-argument? (inspect e after) other-target)
                "it is the platform of the action, and an argument of the compiler"))))
      (step log "control"
        (k/with-row "control: the old action does not match the new platform and argument"
          (fn []
            (is (not (platform-and-argument? (inspect e before) other-target))
                "control: the old action does not match the new platform and argument")))))))
