(ns package.case.installed-pair
  (:require [package.cases :as p]
            [sexp-lang.string :refer [split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def operation-ms p/operation-timeout-ms)
(def build-ms 90000)
(def label "sample:hlab-sample")
(def engine-files ["hlab-build" "hlab-build-real" "ld-linux-x86-64.so.2" "libc.so.6" "libm.so.6"])
(def package-files ["hlab-package" "hlab-package-real" "ld-linux-x86-64.so.2" "libc.so.6" "libm.so.6"])

(defn- same-tree [e left right row]
  (get (p/for-row row (fn [] (p/box e ["same-tree" left right]))) :stdout))

(deftest root [installed log]
  (t/with-environment [e installed {} operation-ms]
    (let [base (p/root e)
          c (p/start-case e "root")
          target (str base "/installed")
          engine (str base "/engine")
          packager (str base "/packager")
          nested (str target "/hlab-package")
          copied (str (get c :dir) "/engine-files")
          row "a package is installed with what it requires: the root is the union"
          directories #{target nested}
          files (concat (map (fn [name] (str target "/" name)) engine-files)
                        (map (fn [name] (str nested "/" name)) package-files))
          entries (p/for-row row (fn [] (p/listing e [target])))]
      (step log row
        (is (= (sort (concat directories files)) (sort (map first entries))) row)
        (is (= directories (into #{} (for [[path kind] entries :when (= "directory" kind)] path))) row)
        (p/for-row row
          (fn []
            (p/box e ["mkdir" copied])
            (for [name engine-files]
              (p/box e ["copy" (str target "/" name) (str copied "/" name)]))))
        (is (= "same\n" (same-tree e copied engine row)) (str row ": the engine files agree"))
        (is (= "same\n" (same-tree e nested packager row)) (str row ": the package manager files agree")))
      (step log "each file is executable, or not, as its package says"
        (let [row "each file is executable, or not, as its package says"
              executable #{(str target "/hlab-build") (str nested "/hlab-package")
                           (str target "/ld-linux-x86-64.so.2") (str nested "/ld-linux-x86-64.so.2")}
              expected (into {} (for [path files]
                                 [path ["file" (if (contains? executable path) "executable" "plain")]]))
              actual (into {} (for [[path kind] entries :when (not (contains? directories path))]
                               [path (vec (take 2 (split kind " " 3)))]))]
          (is (= expected actual) row)))
      (step log "control"
        (let [answer (same-tree e nested engine "control: the package manager and engine trees differ")]
          (is (and (string? answer) (not= "" answer) (not= "same\n" answer))
              "control: the package manager and engine trees differ"))))))

(deftest usage [installed log]
  (t/with-environment [e installed {} operation-ms]
    (let [row "installed/hlab-package/hlab-package with no argument"
          run (p/for-row row
                (fn []
                  (t/run e (assoc t/plain-fields :arguments ["installed/hlab-package/hlab-package"])
                         operation-ms)))]
      (is (= 2 (get run :exit)) (str row ": status 2"))
      (is (= "error usage expected candidate or install\n" (get run :stderr)) row))))

(defn- empty-work [e c row]
  (let [work (get c :private)]
    (is (= [[work "directory"]] (p/for-row row (fn [] (p/listing e [work]))))
        (str row ": the private directory is empty"))))

(deftest fixture-candidate [installed log]
  (t/with-environment [e installed {} operation-ms]
    (let [base (p/root e)
          first-case (p/packaged e (p/start-case e "built-packager"))
          second-case (merge (p/start-case e "installed-packager")
                             (select-keys first-case [:ws :config :build-config]))
          second-case (assoc second-case :traces (str (get second-case :dir) "/traces"))
          _ (p/create-store e second-case)
          _ (p/box e ["mkdir" (get second-case :traces)])
          row "each pair builds"
          refs (for [[c packager engine] [[first-case "packager/hlab-package" "engine/hlab-build"]
                                         [second-case "installed/hlab-package/hlab-package" "installed/hlab-build"]]]
                 (step log packager
                   (let [built (p/for-row row
                                 (fn [] (p/candidate-using e c "build" (str base "/" packager)
                                                           (str base "/" engine) [] [label] build-ms)))
                         run (get built :run)
                         answer (get (p/references run) :candidate)]
                     (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
                     (is (some (fn [line] (starts-with? line "request ")) (split-lines (get built :trace)))
                         (str row ": the trace has a request"))
                     (is (p/fixture-actions? built #{label}) (str row ": only the fixture builds"))
                     (empty-work e c row)
                     answer)))]
      (is (and (= 2 (count refs)) (every? some? refs) (apply = refs))
          "the installed pair makes the candidate that the built package manager makes"))))
