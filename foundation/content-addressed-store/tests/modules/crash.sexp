(ns content-addressed-store.crash
  (:require [content-addressed-store.cases :refer [box create-store import listing object-path
                                                  operation-timeout-ms printed program put-blob
                                                  refused-with? start-case store-command
                                                  store-tool together verify]]
            [sexp-lang.string :refer [split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def publication-timeout-ms 5000)
(def retry-timeout-ms 30000)
(def publication-rounds 32)
(def ack-bytes "original blob\n")
(def storage-header-bytes 5)

(defn- forest [e path]
  (together e (mapcat (fn [i]
                        (let [dir (str path "/d" i)]
                          [["mkdir" dir] ["write" (str dir "/data") (str i "\n")]]))
                      (range 192))
            operation-timeout-ms))

(defn- remove-leftovers [e c]
  (let [tmp (str (get c :store) "/tmp")
        entries (listing e [tmp])]
    (is (= [tmp "directory"] (first entries)) "the store has a tmp/ directory")
    (when (seq (rest entries))
      (let [result (verify e c "check")]
        (for [[path kind] (rest entries)]
          (do
            (is (starts-with? kind "file ") (str "the tmp/ entry " path " is a temporary file"))
            (is (refused-with? result (str "temporary: tmp/" (subs path (inc (count tmp))) "\n"))
                (str "a leftover is reported: verify fails and names " path
                     ": " (get result :stderr)))))
        (box e (into ["remove"] (mapv first (rest entries))))))))

(defn- materializes [e c source ref name message]
  (let [destination (str (get c :dir) "/" name)]
    (t/succeeded (store-tool e ["materialize" (get c :store) ref destination "writable"]))
    (is (= "same\n" (printed (box e ["same-tree" source destination]) :stdout)) message)))

(defn- verifies [e c message]
  (let [result (verify e c "check")]
    (is (= 0 (get result :exit)) (str message ": " (get result :stderr)))))

(defn- check-forest [e c source first-subtree]
  (let [dir (get c :store)
        first-object (object-path c first-subtree)
        trees (filter (fn [[_ kind]] (starts-with? kind "file "))
                      (listing e [(str dir "/objects/tree")]))
        leaf-size (+ storage-header-bytes (parse-number (second (split first-subtree ","))))
        ; Every child is a one-file tree with the entry name "data". Their stored sizes
        ; are identical; only the forest root has a different size.
        roots (for [[path kind] trees
                    :let [size (parse-number (last (split kind " ")))]
                    :when (not= size leaf-size)]
                (str "tree," (- size storage-header-bytes) "," (last (split path "/"))))]
    (is (some (fn [[path _]] (= path first-object)) trees)
        "the published d0 subtree is still present")
    (is (<= (count roots) 1) "at most one forest root was published")
    ; A linked root is independent of stdout. With no root, only complete children may remain.
    (when-let [forest-root (first roots)]
      (materializes e c source forest-root "recovered"
                    "if the forest root was published, all of its subtree is present byte for byte"))))

(defn- crash-round [e c source ack-file first-subtree delay]
  (let [dir (get c :store)
        child (str (get c :dir) "/imp")
        first-object (object-path c first-subtree)]
    (create-store e c)
    (let [ack (put-blob e c ack-file)]
      (together e [(into ["start" child "--"] (store-command c ["import" dir source]))
                   ["await-file" first-object publication-timeout-ms]
                   ["pause" delay]
                   ["signal" child "SIGKILL"]
                   ["wait" child publication-timeout-ms]]
                operation-timeout-ms)
      (let [result (program e c child)]
        (is (= "SIGKILL" (get result :signal))
            (str "the import was killed while it published: " result))
        (is (= "" (get result :stdout)) "imp.out is empty: no reference was printed"))
      (is (= ack-bytes (printed (t/succeeded (store-tool e ["read" dir ack])) :stdout))
          "what was there is still there: read of ACK gives its bytes")
      (remove-leftovers e c)
      (verifies e c "the store is whole: verify passes")
      (check-forest e c source first-subtree))))

(deftest crash [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (let [known (start-case e "known")
          source (str (get known :dir) "/forest")
          ack-file (str (get known :dir) "/ack")]
      (forest e source)
      (box e ["write" ack-file ack-bytes])
      (create-store e known)
      (let [first-subtree (import e known (str source "/d0"))]
        (reduce (fn [seed round]
                  (let [next (mod (+ (* seed 25173) 13849) 65536)
                        delay (mod next 8000)
                        name (str "crash-" next)
                        c (start-case e name)]
                    (step log (str name " at " delay " microseconds")
                      (crash-round e c source ack-file first-subtree delay))
                    (when (= (inc round) publication-rounds)
                      (step log "retry the last interrupted import"
                        (let [command (assoc t/plain-fields :arguments
                                             (store-command c ["import" (get c :store) source]))
                              result (t/succeeded (t/run e command retry-timeout-ms))
                              refs (split-lines (printed result :stdout))]
                          (is (= 1 (count refs)) "a later import prints one forest reference")
                          (verifies e c "verify passes after the retry")
                          (materializes e c source (first refs) "retried"
                                        "a later import completes the forest byte for byte"))))
                    next))
                1709 (range publication-rounds))))))
