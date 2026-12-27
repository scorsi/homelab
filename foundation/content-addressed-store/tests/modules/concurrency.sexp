(ns content-addressed-store.concurrency
  (:require [content-addressed-store.cases :refer [box create-store damage listing
                                                  operation-timeout-ms printed program put-blob
                                                  read-bytes reference-id start-case store-command
                                                  store-tool together verify]]
            [sexp-lang.string :refer [includes? split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def racer-timeout-ms 10000)

(defn- race [e c commands]
  (let [dir (get c :dir)
        bin (str dir "/bin")
        racer (str bin "/racer")
        gate (str dir "/start")
        racers (mapv (fn [n] (str dir "/writer-" n)) (range (count commands)))
        starts (mapv (fn [name arguments] (into ["start" name "--" racer] arguments))
                     racers commands)
        waits (mapv (fn [name] ["wait" name racer-timeout-ms]) racers)]
    (together e [["mkdir" bin]
                 ["overlay" "box" bin]
                 ["copy" (str bin "/box") racer]
                 ["write" (str racer ".plan")
                  (str "wait " gate " " racer-timeout-ms "\n"
                       "exec " (first (store-command c [])) "\n")]]
              operation-timeout-ms)
    (together e (concat starts [["write" gate ""]] waits) operation-timeout-ms)
    (mapv (fn [name]
            (let [result (program e c name)]
              (is (= 0 (get result :exit)) (str name " succeeds: " result))
              result))
          racers)))

(defn- verifies [e c]
  (let [result (verify e c "check")]
    (is (= 0 (get result :exit)) (str "verify passes: " (get result :stderr)))))

(deftest competing-repairs [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (step log "eight puts of a damaged blob"
      (let [c (start-case e "competing-repairs")
            file (str (get c :dir) "/blob")]
        (box e ["write" file "original blob\n"])
        (create-store e c)
        (let [ref (put-blob e c file)
              damaged (damage e c ref)
              results (race e c (repeat 8 ["put-blob" (get c :store) file]))
              notices (filter (fn [text] (not= "" text)) (mapv (fn [result] (get result :stderr)) results))
              id (reference-id ref)
              quarantine (str (get c :store) "/quarantine")
              entries (rest (listing e [quarantine]))]
          (for [result results]
            (is (= (str ref "\n") (get result :stdout)) "each put prints the reference"))
          (is (= 1 (count notices)) "one put, and one only, says on standard error that it repaired")
          (is (includes? (first notices) (str "quarantined corrupt blob/" id))
              (str "the repair notice names the object " id ": " (first notices)))
          (is (and (= 1 (count entries)) (starts-with? (second (first entries)) "file "))
              "quarantine/ holds one file")
          (is (= damaged (read-bytes e c (first (first entries))))
              "the one file in quarantine/ holds the damaged bytes")
          (verifies e c))))))

(defn- writer-sources [e c]
  (let [a (str (get c :dir) "/a")
        b (str (get c :dir) "/b")
        shared (mapv (fn [i] ["write" (str a "/shared" i) (str "shared object " i "\n")])
                     (range 32))]
    (together e (concat [["mkdir" a] ["write" (str a "/common") "original blob\n"]]
                        shared
                        [["copy" a b]
                         ["write" (str a "/unique") "A\n"]
                         ["write" (str b "/unique") "B\n"]])
              operation-timeout-ms)
    [a b]))

(deftest overlapping-writers [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (let [c (start-case e "overlapping-writers")
          sources (writer-sources e c)
          dir (get c :store)
          commands (mapv (fn [source] ["import" dir source]) sources)]
      (create-store e c)
      (step log "four imports of each tree"
        (let [results (race e c (apply concat (repeat 4 commands)))]
          (verifies e c)
          (for [i (range (count sources))]
            (let [source (nth sources i)
                  output (get (nth results i) :stdout)
                  ref (first (split-lines output))
                  destination (str (get c :dir) "/output-" i)]
              (reference-id ref)
              (for [writer (range i (count results) (count sources))]
                (is (= (str ref "\n") (get (nth results writer) :stdout))
                    (str "the four writers of " source " print one reference")))
              (t/succeeded (store-tool e ["materialize" dir ref destination "writable"]))
              (is (= "same\n" (printed (box e ["same-tree" source destination]) :stdout))
                  (str "materialized " source " has its own file and the common files byte for byte"))))
          (verifies e c))))))
