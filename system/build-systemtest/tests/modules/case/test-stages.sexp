(ns build.case.test-stages
  (:require [build.cases :refer [action-environment actions add-fixture box build build-timeout-ms
                                 create-store inspector key-of listing relative reproduce
                                 stand-in-toolchain start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? join split starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def label "staged:check")

(defn check-build [e c tag]
  (build e c tag [] [label] build-timeout-ms))

(defn absent? [e path]
  (= [[path "absent"]] (listing e [path])))

; The output directory itself may be there.
(defn nothing-under? [e path]
  (contains? #{[[path "absent"]] [[path "directory"]]} (listing e [path])))

(defn store-tool [e arguments]
  (t/succeeded (t/run e (assoc t/plain-fields
                               :arguments (into ["store-tool/cas-test-tool"] arguments))
                      operation-timeout-ms)))

; The reference of the one output of the entry of a compile key, the entry being held to its form.
(defn executable-reference [e c key]
  (let [entry (str (get c :index) "/entries/" (subs key 0 2) "/" key)
        lines (split (get (inspector e ["index-entry" entry]) :stdout) "\n" -1)
        prefix "output test executable "]
    (is (= (str "key " key) (first lines)) "the entry has the key of its name")
    (is (= 4 (count lines)) "the entry has one output: a key, an output, a checksum")
    (is (starts-with? (nth lines 1) prefix) "the one output of the entry is test, executable")
    (subs (nth lines 1) (count prefix))))

; The file of an object, as the document of the store places it.
(defn object-path [store reference]
  (let [[kind _ id] (split reference "," 3)]
    (str store "/objects/" kind "/" (subs id 3 5) "/" id)))

(def digits (into #{} (codepoints "0123456789")))

(defn leading-number [text]
  (subs text 0 (count (take-while (fn [character] (contains? digits character))
                                  (codepoints text)))))

(defn duration? [text]
  (let [[whole fraction] (split (subs text 0 (max 0 (dec (count text)))) "." 2)]
    (and (ends-with? text "s")
         (some? fraction)
         (every? (fn [part] (and (not (= "" part)) (= part (leading-number part))))
                 [whole fraction]))))

; A report of the test harness without the one thing that two runs do not share: the duration at the
; end of its one line test result.
(defn without-duration [report]
  (let [lines (split report "\n" -1)
        summary? (fn [line] (starts-with? line "test result: "))]
    (is (= 1 (count (filter summary? lines))) "the report has one line test result")
    (join "\n"
          (map (fn [line]
                 (if (summary? line)
                   (let [[start duration] (split line "finished in " 2)]
                     (is (and (some? duration) (duration? duration))
                         "the line test result ends with a duration")
                     (str start "finished in DURATION"))
                   line))
               lines))))

(deftest test-stages [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "test-stages")
          package (str (get c :ws) "/foundation/staged")
          action (str (get c :scratch) "/action")
          work (str action "/work")
          kept-stdout (str (get c :dir) "/bad-run.stdout")
          kept-stderr (str (get c :dir) "/bad-run.stderr")
          oracle-store (str (get c :dir) "/oracle-store")]
      (add-fixture e c "test-stages")
      (stand-in-toolchain e c [])
      (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                         :namespaces :fixture :toolchain-root (get c :toolchain)})
      (create-store e c)
      (let [bad (step log "failing-run"
                  (let [bad (check-build e c "bad")
                        run (get bad :run)]
                    (is (= 1 (get run :exit)) "status 1")
                    (is (= 2 (count (get bad :requests))) "two requests")
                    (is (some? (key-of run "executed" label "compile")) "compile executed")
                    (is (some? (key-of run "failed" label "run")) "run failed")
                    (is (nothing-under? e (get bad :out)) "nothing under bad.out")
                    bad))
            compile-key (key-of (get bad :run) "executed" label "compile")
            failed-key (key-of (get bad :run) "failed" label "run")
            reference
            (step log "stored-executable"
              ; Kept first: the reproduction takes the place of the engine's action.
              (box e ["copy" (str action "/out/stdout") kept-stdout])
              (box e ["copy" (str action "/out/stderr") kept-stderr])
              (let [reference (executable-reference e c compile-key)
                    object (store-tool e ["read" (get c :store) reference])]
                (is (= (nth (split reference "," 3) 1) (str (get object :stdout-bytes)))
                    "the object of the one output is whole in the store")
                (t/succeeded
                  (reproduce e c :pinned package ["test.rs" "compile-only.txt"]
                             [(str "-Clinker=" (get c :toolchain) "/link") "-Clinker-flavor=gcc"
                              "--edition=2024" "--crate-name=staged" "--test"
                              "--target=x86_64-unknown-linux-gnu" "-Copt-level=0" "test.rs"
                              "-o" "../test"]))
                ; An object file is a header and the bytes: the independent executable is put in a
                ; store of its own, and the two files are compared whole.
                (store-tool e ["create" oracle-store "1" "b3" "none"])
                (let [independent (first (split (get (store-tool e ["put-blob" oracle-store
                                                                   (str action "/test")])
                                                     :stdout)
                                                "\n" 2))]
                  (is (= independent reference)
                      "the entry names the bytes of the independent executable")
                  (is (= "same\n"
                         (get (inspector e ["same" (object-path (get c :store) reference)
                                            (object-path oracle-store independent)])
                              :stdout))
                      "the object has the bytes of the independent executable"))
                reference))]
        (step log "independent-run"
          (box e ["remove" work])
          (box e ["mkdir" work])
          (box e ["copy" (str package "/runtime.txt") (str work "/runtime.txt")])
          (let [run (t/run e {:arguments ["../test" "--test-threads=1"]
                              :directory (relative c work)
                              :environment (action-environment e c)
                              :input nil}
                           operation-timeout-ms)
                exit (get run :exit)
                kept (fn [path] (t/read-file e (relative c path) operation-timeout-ms))
                named (split (get (get bad :run) :stderr) "exited with status " 2)]
            (is (and (some? exit) (not (= 0 exit))) "a status that is not 0")
            (is (= 2 (count named)) "standard error of the build says exited with status")
            (is (= (str exit) (leading-number (nth named 1)))
                "standard error of the build names the status of the independent run")
            (is (= (without-duration (get run :stdout)) (without-duration (kept kept-stdout)))
                "the kept stdout is that of the independent run but for the duration")
            (is (= (get run :stderr) (kept kept-stderr))
                "the kept stderr is equal to that of the independent run")))
        (let [fixed
              (step log "runtime-only"
                (box e ["write" (str package "/runtime.txt") "ready\n"])
                (let [fixed (check-build e c "fixed")
                      run (get fixed :run)
                      run-key (key-of run "executed" label "run")]
                  (is (= 0 (get run :exit)) (str "status 0: " (get run :stderr)))
                  (is (= compile-key (key-of run "hit" label "compile"))
                      "compile hit with the first key")
                  (is (= 1 (count (get fixed :requests))) "one request")
                  (is (and (some? run-key) (not (= failed-key run-key)))
                      "run executed with another key than the failed one")
                  ; The other input is there: the absence is not that of an emptied directory.
                  (is (= [[(str work "/runtime.txt") "file plain 6"]
                          [(str work "/compile-only.txt") "absent"]]
                         (listing e [(str work "/runtime.txt") (str work "/compile-only.txt")]))
                      "scratch/action/work/compile-only.txt is absent")
                  (is (not (= "" (t/read-file e (relative c (str (get fixed :out)
                                                                 "/staged/check/stderr"))
                                              operation-timeout-ms)))
                      "fixed.out/staged/check/stderr is not empty")
                  (is (= "start\n"
                         (try (t/read-file e (relative c (str work "/starts")) operation-timeout-ms)
                              (catch :test/no-file _ nil)))
                      "a run starts its executable once")
                  fixed))]
          (step log "compile-only"
            (box e ["write" (str package "/compile-only.txt") "another unused compile input\n"])
            (let [recompiled (check-build e c "recompiled")
                  run (get recompiled :run)
                  new-key (key-of run "executed" label "compile")]
              (is (= 0 (get run :exit)) (str "status 0: " (get run :stderr)))
              (is (= 1 (count (get recompiled :requests))) "one request")
              (is (and (some? new-key) (not (= compile-key new-key)))
                  "compile executed with a new key")
              (is (= reference (executable-reference e c new-key))
                  "the entry of the new key has the same reference")
              (is (= (key-of (get fixed :run) "executed" label "run")
                     (key-of run "hit" label "run"))
                  "run hit with the key that fixed executed")
              (is (= [[(str work "/compile-only.txt") "file plain 29"]
                      [(str work "/runtime.txt") "absent"]]
                     (listing e [(str work "/compile-only.txt") (str work "/runtime.txt")]))
                  "scratch/action/work/runtime.txt is absent")
              (is (= "same\n"
                     (get (box e ["same-tree" (str (get fixed :out) "/staged/check")
                                  (str (get recompiled :out) "/staged/check")])
                          :stdout))
                  "fixed.out/staged/check and recompiled.out/staged/check are the same tree"))))
        (step log "compile-failure"
          (box e ["write" (str package "/test.rs") "this will not compile\n"])
          (let [broken (check-build e c "broken")
                run (get broken :run)]
            (is (= 1 (get run :exit)) "status 1")
            (is (some? (key-of run "failed" label "compile")) "compile failed")
            (is (= 1 (count (get broken :requests))) "one request")
            (is (not-any? (fn [[_ _ action-name _]] (= "run" action-name)) (actions run)) "no run")
            (is (nothing-under? e (get broken :out)) "nothing under broken.out")))))))
