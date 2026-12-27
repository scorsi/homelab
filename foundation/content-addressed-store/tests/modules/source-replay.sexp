(ns content-addressed-store.source-replay
  (:require [content-addressed-store.cases :refer [box create-store damage import listing
                                                  operation-timeout-ms printed program put-blob
                                                  read-bytes read-file reference-id refused-with? start-case
                                                  store-command store-tool together verify]]
            [sexp-lang.string :refer [last-index-of split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(defn- source [c]
  (str (get c :root) "/repo/foundation/content-addressed-store/src"))

(defn- check-modes [e source entries dest file-mode executable-mode]
  (let [lines (split-lines (printed (box e ["modes" dest]) :stdout))
        modes (into {} (mapv (fn [line]
                               (let [separator (last-index-of line " ")]
                                 [(subs line 0 separator) (subs line (inc separator))]))
                             lines))]
    (for [[path kind] entries]
      (let [expected (cond
                       (= "directory" kind) executable-mode
                       (starts-with? kind "file executable ") executable-mode
                       (starts-with? kind "file plain ") file-mode
                       :else nil)
            restored (str dest (subs path (count source)))]
        ; same-tree already compares links; the store's mode table covers files and directories.
        (when (some? expected)
          (is (= expected (get modes restored))
              (str "the restored modes are the store's: " restored)))))))

(deftest round-trip [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (let [c (start-case e "round-trip")
          src (source c)
          entries (listing e [src])
          _ (create-store e c)
          ref (import e c src)]
      (for [[mode file-mode executable-mode] [["writable" "0644" "0755"]
                                               ["readonly" "0444" "0555"]]]
        (step log mode
          (let [dest (str (get c :dir) "/" mode)
                invocation (str (get c :dir) "/materialize-" mode)]
            (together e [["mask" "077"]
                         (into ["run" invocation operation-timeout-ms "--"]
                               (store-command c ["materialize" (get c :store) ref dest mode]))]
                      (+ operation-timeout-ms 5000))
            (t/succeeded (program e c invocation))
            (is (= "same\n" (printed (box e ["same-tree" src dest]) :stdout))
                (str "the " mode " copy is the same tree as SRC"))
            (check-modes e src entries dest file-mode executable-mode))))
      (step log "reimport the writable copy"
        (is (= ref (import e c (str (get c :dir) "/writable")))
            "the copy gives the reference of SRC: times are no part of it")))))

(deftest corruption-and-repair [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (let [c (start-case e "corruption-and-repair")
          original (str (source c) "/lib.rs")
          _ (create-store e c)
          ref (put-blob e c original)
          id (reference-id ref)]
      (step log "read and verify a damaged source blob"
        (damage e c ref)
        (is (refused-with? (store-tool e ["read" (get c :store) ref]) id)
            (str "read fails and names the object " id))
        (is (refused-with? (verify e c "check") id)
            (str "verify fails and names the object " id)))
      (step log "repair the source blob"
        (is (= ref (put-blob e c original)) "the put gives the same reference")
        (let [result (verify e c "check")]
          (is (= 0 (get result :exit)) (str "verify passes: " (get result :stderr))))
        (let [invocation (str (get c :dir) "/recovered")]
          (together e [(into ["run" invocation operation-timeout-ms "--"]
                             (store-command c ["read" (get c :store) ref]))]
                    (+ operation-timeout-ms 5000))
          (is (= "exited 0\n" (read-file e c (str invocation ".status")))
              "read of the repaired blob succeeds")
          (is (= (read-bytes e c original) (read-bytes e c (str invocation ".out")))
              "read gives the bytes of the file"))))))
