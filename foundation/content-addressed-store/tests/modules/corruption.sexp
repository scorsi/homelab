(ns content-addressed-store.corruption
  (:require [content-addressed-store.cases :refer [box create-store damage import listing object-path
                                                  operation-timeout-ms printed put-blob quarantined?
                                                  read-bytes reference-id refused-with? start-case
                                                  store-tool together verify]]
            [sexp-lang.string :refer [split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(defn- fixture [e name]
  (let [c (start-case e name)
        source (str (get c :dir) "/fixture")
        file (str source "/file")]
    (together e [["mkdir" source] ["write" file "original blob\n"]] operation-timeout-ms)
    (create-store e c)
    (assoc c :source source :file file)))

(defn- read-and-verify [e c ref damaged]
  (let [path (object-path c ref)
        id (reference-id ref)
        read-result (store-tool e ["read" (get c :store) ref])]
    (is (refused-with? read-result id) (str "read fails and names the object " id))
    (is (= damaged (read-bytes e c path)) "read leaves its damaged bytes as they are")
    (is (refused-with? (verify e c "check") id) (str "verify fails and names the object " id))
    (is (= damaged (read-bytes e c path)) "verify leaves its damaged bytes as they are")))

(defn- verifies [e c message]
  (let [result (verify e c "check")]
    (is (= 0 (get result :exit)) (str message ": " (get result :stderr)))))

(deftest flipped-and-repaired [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (step log "empty input"
      (is (= "b3:af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262\n"
             (printed (t/succeeded (store-tool e ["hash-blob"])) :stdout))
          "hash-blob of an empty input gives the published empty blob id"))
    (let [c (fixture e "flipped-and-repaired")
          blob (put-blob e c (get c :file))
          tree (import e c (get c :source))]
      (for [[kind ref republish] [["blob" blob (fn [] (put-blob e c (get c :file)))]
                                  ["tree" tree (fn [] (import e c (get c :source)))]]]
        (step log kind
          (let [damaged (damage e c ref)]
            (read-and-verify e c ref damaged)
            (is (= ref (republish)) "the put gives the same reference")
            (is (quarantined? e c damaged) "the damaged bytes are kept in quarantine/")
            (verifies e c "verify then passes")))))))

(deftest dedup-rechecks [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (step log "put immediately after damage"
      (let [c (fixture e "dedup-rechecks")
            ref (put-blob e c (get c :file))
            damaged (damage e c ref)]
        ; No store read or verify after damaging the object and before the put.
        (is (= ref (put-blob e c (get c :file))) "the put gives the same reference")
        (is (quarantined? e c damaged)
            "a put does not trust a copy that is there: the damaged bytes are in quarantine/")
        (verifies e c "verify passes after the dedup repair")))))

(deftest explicit-quarantine [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (let [c (fixture e "explicit-quarantine")
          tree (import e c (get c :source))
          closure (t/succeeded (store-tool e ["closure" (get c :store) tree]))
          blobs (filter (fn [ref] (starts-with? ref "blob,"))
                        (split-lines (printed closure :stdout)))
          _ (is (= 1 (count blobs)) "the one-file tree references one blob")
          ref (first blobs)
          id (reference-id ref)
          path (object-path c ref)
          leftover (str (get c :store) "/tmp/leftover")]
      (step log "quarantine and repair"
        (let [damaged (damage e c ref)]
          (is (refused-with? (verify e c "quarantine") id)
              (str "the quarantine names the object " id))
          (is (= [[path "absent"]] (listing e [path])) "the object is gone from its place")
          (is (quarantined? e c damaged) "the object has its damaged bytes in quarantine/")
          (is (refused-with? (verify e c "check") (str "missing " ref))
              (str "verify names the object as missing: " id))
          (is (= ref (put-blob e c (get c :file))) "the put repairs and gives the same reference")
          (verifies e c "verify passes after the put repairs")))
      (step log "temporary leftover"
        (box e ["write" leftover ""])
        (is (refused-with? (verify e c "check") "tmp/leftover")
            "a leftover of tmp/ fails verify by its name")
        (is (= [[leftover "file plain 0"]] (listing e [leftover])) "the leftover is left there")
        (box e ["remove" leftover])
        (verifies e c "verify passes after removing the leftover")))))
