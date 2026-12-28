(ns package.case.configuration
  (:require [package.cases :refer [box candidate diagnostic-line? empty-package-case engine-not-started
                                   for-row keep-tree kept? listing operation-timeout-ms relative untouched-engine]]
            [sexp-lang.string :refer [join split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def witness "(defpackage witness {:build [] :commands [] :requires []})\n")

(defn- config-path [c name]
  (str (get c :dir) "/" name))

(defn- normal-lines [e c]
  (split-lines (t/read-file e (relative c (config-path c "package-config")) operation-timeout-ms)))

(defn- lines-text [lines]
  (str (join "\n" lines) "\n"))

(defn- read-config [e c engine path]
  (candidate e c engine ["--config" path] ["build-engine:witness"] operation-timeout-ms))

(defn- after-refusal [e c row]
  (let [store-row (str row ": the store is the same tree")
        private-row (str row ": PRIVATE is empty")
        work (get c :private)]
    (is (for-row store-row (fn [] (kept? e (get c :store)))) store-row)
    (is (= [[work "directory"]] (for-row private-row (fn [] (listing e [work])))) private-row)))

(defn- refused [e c engine path reason row]
  (for-row row (fn [] (keep-tree e (get c :store))))
  (let [run (for-row row (fn [] (read-config e c engine path)))]
    (is (= 2 (get run :exit)) (str row ": status 2"))
    (is (= (str "error config " path ": " reason "\n") (get run :stderr)) row)
    (engine-not-started e c)
    (is (= "" (get run :stdout)) (str row ": standard output is empty"))
    (after-refusal e c row)))

(deftest missing [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (empty-package-case e "missing" witness)
          engine (untouched-engine e c)
          lines (normal-lines e c)
          reasons ["package-manager-config 1" "eval-time-limit-ms" "eval-memory-limit-bytes"
                   "eval-depth-limit" "language-library"]
          commands (mapv vector (range (count lines)) reasons)]
      (is (= 5 (count lines) (count commands)) "five missing-line commands: one per required line")
      (for [[index reason] commands]
        (let [path (config-path c reason)
              row (str "missing " reason)]
          (step log row
            (for-row row (fn [] (box e ["write" path
                                        (lines-text (concat (take index lines)
                                                            (drop (inc index) lines)))])))
            (refused e c engine path row row)))))))

(defn- malformed-cases [lines]
  [["version" 1 (lines-text (assoc lines 0 "package-manager-config 2")) nil]
   ["time-zero" 2 (lines-text (assoc lines 1 "eval-time-limit-ms 0")) nil]
   ["memory-overflow" 3 (lines-text (assoc lines 2 "eval-memory-limit-bytes 18446744073709551616")) nil]
   ["depth-overflow" 4 (lines-text (assoc lines 3 "eval-depth-limit 10001")) nil]
   ["library-parent" 5 (lines-text (assoc lines 4 "language-library ../bad")) nil]
   ["duplicate" 6 (lines-text (conj lines "language-library foundation/sexp-lang")) nil]
   ["blank" 6 (lines-text (conj lines "")) nil]
   ["namespace-relative" 6 (lines-text (conj lines "namespace-project system/package-manager")) nil]
   ["unknown" 6 (lines-text (conj lines "other value")) nil]
   ["nul" 6 (str (lines-text lines) "namespace-project /some") "00"]
   ["utf8" 6 (str (lines-text lines) "namespace-project /some") "ff"]
   ["final-lf" nil "package-manager-config 1" nil]])

(deftest malformed [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (empty-package-case e "malformed" witness)
          engine (untouched-engine e c)
          commands (malformed-cases (normal-lines e c))]
      (is (= 12 (count commands)) "twelve malformed configuration commands")
      (for [[problem line content byte] commands]
        (let [path (config-path c problem)
              row (if line (str "malformed or duplicate line " line) "missing final LF")]
          (step log problem
            (for-row row
              (fn []
                (box e ["write" path content])
                (when byte (box e ["append-bytes" path (str byte "77686572650a") "1"]))))
            (refused e c engine path row row)))))))

(deftest unreadable [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (empty-package-case e "unreadable" witness)
          engine (untouched-engine e c)
          path (config-path c "absent")
          row "unreadable configuration"
          _ (for-row row (fn [] (keep-tree e (get c :store))))
          run (for-row row (fn [] (read-config e c engine path)))]
      (is (= 2 (get run :exit)) "unreadable configuration: status 2")
      (is (diagnostic-line? run "error config " ": No such file or directory")
          "unreadable configuration: one line with the system's reason")
      (step log "control"
        (let [stderr (get run :stderr)
              doubled (assoc run :stderr (str stderr stderr))]
          (is (not (diagnostic-line? doubled "error config " ": No such file or directory"))
              "control: matching first and last text does not make two lines one")))
      (engine-not-started e c)
      (after-refusal e c row))))

(deftest reordered [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (empty-package-case e "reordered" witness)
          engine (untouched-engine e c)
          external (config-path c "external space/system/extra-vocabulary")
          config (config-path c "reordered-config")
          row "the order of the lines is nothing, and a path may hold a space"
          normal (for-row row (fn [] (read-config e c engine (config-path c "package-config"))))]
      (is (= 0 (get normal :exit)) (str row ": the original succeeds: " (get normal :stderr)))
      (engine-not-started e c)
      (for-row row
        (fn []
          (box e ["mkdir" external ";" "write" (str external "/build.sexp")
                  "(ns build {:project \"extra-vocabulary\" :product \"extra\"})\n"
                  ";" "write" config (lines-text (cons (str "namespace-project " external)
                                                       (reverse (sort (normal-lines e c)))))])))
      (let [changed (for-row row (fn [] (read-config e c engine config)))]
        (is (= 0 (get changed :exit)) (str row ": the reordered file succeeds: " (get changed :stderr)))
        (is (and (string? (get normal :stdout)) (= (get normal :stdout) (get changed :stdout))) row)
        (engine-not-started e c)))))
