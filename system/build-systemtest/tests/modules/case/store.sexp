(ns build.case.store
  (:require [build.case.test-stages :refer [executable-reference nothing-under? store-tool
                                            without-duration]]
            [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? includes? split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is testing]]
            [test.scenario :as t :refer [step]]))

(def archive-label "content-addressed-store:archive")
(def test-label "content-addressed-store:test")
(def library "libcontent_addressed_store.a")
(def test-inputs ["tests/unit.rs" "tests/canonical.rs" "tests/import.rs"
                  "tests/canonical.tsv" "tests/blake3-official.tsv"])
(def rust-arguments ["--edition=2024" "--crate-name=content_addressed_store"
                     "--target=x86_64-unknown-linux-gnu"])

(defn- build [e c tag]
  ; Allow pinned Rust builds of the repository to finish on a loaded host.
  (k/build e c tag [] [archive-label test-label] 180000))

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- same? [e a b]
  (= "same\n" (get (k/inspector e ["same" a b]) :stdout)))

(defn- compare-control [e c original]
  (let [changed (str (get c :dir) "/changed-library")
        kind (second (first (k/listing e [original])))
        size (parse-number (last (split kind " ")))]
    (is (and (starts-with? kind "file ") (integer? size) (pos? size))
        "control: the copy of the library needs a last byte to change")
    (let [offset (dec size)]
      (k/together e [["copy" original changed] ["patch" changed offset "00"]] operation-timeout-ms)
      ; If the archive ended in 00 already, ff certainly changes that byte.
      (when (= "same\n" (get (k/inspector e ["same" original changed]) :stdout))
        (k/box e ["patch" changed (str offset) "ff"]))
      (is (not (same? e original changed))
          "control: the comparison says that the bytes differ"))))

(defn- file? [e path]
  (starts-with? (second (first (k/listing e [path]))) "file "))

(defn- status [build expected message]
  (is (= expected (get-in build [:run :exit])) (str message ": " (get-in build [:run :stderr]))))

(defn- actions [build]
  (sort (map (fn [[verb label action _]] [verb label action]) (k/actions (get build :run)))))

(defn- restored-library [build]
  (str (get build :out) "/content-addressed-store/archive/" library))

(defn- restored-report [build name]
  (str (get build :out) "/content-addressed-store/test/" name))

(defn- archive-reference [build]
  (let [refs (for [line (split-lines (get-in build [:run :stdout]))
                   :let [[verb label name ref] (split line " " 4)]
                   :when (= ["output" archive-label library] [verb label name])]
               ref)]
    (is (and (= 1 (count refs)) (string? (first refs)) (starts-with? (first refs) "blob,"))
        "the report has one blob reference in the library's output line")
    (first refs)))

(defn- sources [e package]
  (let [dir (str package "/src")
        prefix (str dir "/")
        files (for [[path kind] (k/listing e [dir])
                    :when (starts-with? path prefix)
                    :let [name (subs path (count prefix))]
                    :when (and (starts-with? kind "file ") (ends-with? name ".rs")
                               (not (includes? name "/")))]
                (str "src/" name))]
    (is (some (fn [file] (= "src/lib.rs" file)) files) "the package has src/lib.rs")
    files))

(defn- read-blob [e c tag ref]
  ; A library or executable is larger than a command's captured standard output.
  (let [name (str (get c :dir) "/" tag)]
    (k/together e [["run" name operation-timeout-ms "--" "store-tool/cas-test-tool"
                    "read" (get c :store) ref]]
                (+ operation-timeout-ms operation-timeout-ms))
    (is (= "exited 0\n" (text e c (str name ".status")))
        (str tag ": the test tool reads the object at its reference: " (text e c (str name ".err"))))
    (str name ".out")))

(defn- archive-oracle [e c package files cold ref]
  (let [run (k/reproduce e c :uncounted package files
                         (into rust-arguments ["--crate-type=staticlib" "-Copt-level=2"
                                               "-Cpanic=unwind" "-Crelocation-model=pic" "src/lib.rs"
                                               "-o" (str "../out/" library)]))
        independent (str (get c :scratch) "/action/out/" library)]
    (is (= 0 (get run :exit)) (str "archive-oracle: the uncounted compilation succeeds: " (get run :stderr)))
    (is (same? e (restored-library cold) independent)
        "archive-oracle: the library of the build has the bytes of the independent one")
    (is (same? e (read-blob e c "read-archive" ref) independent)
        "archive-oracle: so has the object that the test tool reads at the reference of its output line")))

(defn- test-oracle [e c package files cold]
  (let [compile-key (k/key-of (get cold :run) "executed" test-label "compile")
        compile-entry (k/entry-path c compile-key)
        ref (testing "test-oracle: the entry was a file at INDEX/entries/HH/KEY"
              (is (file? e compile-entry) (str "the entry of the test compile key: " compile-entry))
              (executable-reference e c compile-key))
        stored (read-blob e c "read-test" ref)
        run (k/reproduce e c :pinned package (concat files test-inputs)
                         (into rust-arguments ["--test" "-Copt-level=0" "src/lib.rs" "-o" "../test"]))
        action (str (get c :scratch) "/action")
        work (str action "/work")
        exported (restored-report cold "test")]
    (is (= 0 (get run :exit)) (str "test-oracle: the pinned compiler alone compiles the test: " (get run :stderr)))
    (is (same? e stored (str action "/test"))
        "test-oracle: the stored executable has the bytes of the independent one")
    (is (= [[exported "absent"]] (k/listing e [exported]))
        "test-oracle: the executable is not in the output of the build")
    ; This test declares no runtime files. Recreate the run directory without the compile inputs.
    (k/together e [["remove" work] ["mkdir" work]] operation-timeout-ms)
    (let [independent (t/run e {:arguments ["../test" "--test-threads=1"]
                               :directory (k/relative c work)
                               :environment (k/action-environment e c)
                               :input nil} k/build-timeout-ms)]
      (is (= 0 (get independent :exit))
          (str "test-oracle: the independent run exits with status 0: " (get independent :stderr)))
      (is (= (without-duration (get independent :stdout))
             (without-duration (text e c (restored-report cold "stdout"))))
          "test-oracle: the stdout of the build is its stdout but for the duration")
      (is (= (get independent :stderr) (text e c (restored-report cold "stderr")))
          "test-oracle: the stderr is equal"))))

(defn- corrupt [e c tag code message]
  (let [{:keys [requests out] :as result} (build e c tag)]
    (status result 1 (str message ": status 1"))
    (is (= code (k/error-code (get result :run))) (str message ": " code))
    (is (= [] requests) (str message ": no request"))
    (is (nothing-under? e out) (str message ": nothing under its output"))))

(deftest store [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/pinned-toolchains e (k/start-case e "store") ["rust"])
          package (str (get c :ws) "/foundation/content-addressed-store")
          files (sources e package)
          _ (k/create-store e c)
          cold (step log "cold"
                 (let [result (build e c "b1")]
                   (status result 0 "cold: status 0")
                   (is (= 3 (count (get result :requests)))
                       "cold: three requests: the archive, the compilation of the test, its run")
                   (is (= (sort [["executed" archive-label "compile"]
                                 ["executed" test-label "compile"] ["executed" test-label "run"]])
                          (actions result))
                       "cold: the archive, the compilation of the test, and its run each executed")
                   result))
          ref (archive-reference cold)]
      (step log "archive-oracle" (archive-oracle e c package files cold ref))
      (step log "test-oracle" (test-oracle e c package files cold))
      (step log "unchanged"
        (let [result (build e c "b2")]
          (status result 0 "unchanged: status 0")
          (is (= [] (get result :requests)) "unchanged: no request")
          (is (= (sort [["hit" archive-label "compile"] ["hit" test-label "compile"] ["hit" test-label "run"]])
                 (actions result))
              "unchanged: three hits")
          (is (same? e (restored-library cold) (restored-library result))
              "unchanged: the same library restored")
          (is (same? e (restored-report cold "stdout") (restored-report result "stdout"))
              "unchanged: the same stdout restored")))
      (step log "test-input"
        (k/box e ["append" (str package "/tests/canonical.tsv") "\n" "1"])
        (let [result (build e c "b3")]
          (status result 0 "test-input: status 0")
          (is (= 2 (count (get result :requests))) "test-input: two requests")
          (is (= (sort [["hit" archive-label "compile"]
                        ["executed" test-label "compile"] ["executed" test-label "run"]])
                 (actions result))
              "test-input: the test compiled and run again; the archive hit")))
      (step log "comment"
        (k/box e ["append" (str package "/build.sexp") "; a comment only\n" "1"])
        (let [result (build e c "b4")]
          (status result 0 "comment: status 0")
          (is (= [] (get result :requests)) "comment: no request")))
      (step log "control"
        (testing "control: the comparison says that the bytes differ"
          (compare-control e c (restored-library cold))))
      (let [rebuilt (step log "output-removed"
                      (let [object (k/object-path c ref)]
                        (is (file? e object)
                            (str "output-removed: the object was a file at the path that its reference gives: " object))
                        (k/box e ["remove" object])
                        (let [result (build e c "b5")]
                          (status result 0 "output-removed: status 0")
                          (is (= (sort [["executed" archive-label "compile"]
                                        ["hit" test-label "compile"] ["hit" test-label "run"]])
                                 (actions result))
                              "output-removed: the archive executed again; the two actions of the test hit")
                          result)))]
        (step log "output-corrupt"
          (let [ref (archive-reference rebuilt)
                object (k/object-path c ref)]
            (k/together e [["mode" "0644" object] ["patch" object 40 "58"]] operation-timeout-ms)
            (corrupt e c "b6" "store-corrupt" "output-corrupt")
            (let [repair (store-tool e ["put-blob" (get c :store) (restored-library rebuilt)])]
              (is (= (str ref "\n") (get repair :stdout))
                  "output-corrupt: putting the library of b5 in the store again returns its reference")
              (is (same? e (restored-library rebuilt) (read-blob e c "read-repaired" ref))
                  "output-corrupt: the republished bytes prove the object was repaired"))))
        (step log "index-corrupt"
          (let [key (k/key-of (get rebuilt :run) "executed" archive-label "compile")
                entry (k/entry-path c key)]
            (is (file? e entry) (str "index-corrupt: the entry was a file at INDEX/entries/HH/KEY: " entry))
            (k/box e ["write" entry "garbage"])
            (corrupt e c "b7" "index-corrupt" "index-corrupt")))))))
