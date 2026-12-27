(ns build.case.vectors
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace split split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def table-row "each row of V/expected.tsv")
(def library-row "the order of a list is no part of an identity, and its content is")
(def stable-row "neither is the order of globs or of environment lines; nor a change of a producer's source; nor its name")
(def fields-row "the fields are those of the fixture")
(def refusal-row "what the format refuses is refused")

(def fixtures "repo/system/build-engine/tests/vectors")
(def table-path (str fixtures "/expected.tsv"))
; A policy value encoded by the vectors. Only plan takes it: no directory is created there.
(def vector-scratch "/homelab-action-vector-scratch")

(def vector-ids
  [["base" "vectors:lib" "compile"]
   ["producer" "vectors:lib" "compile"]
   ["base" "vectors:stat" "compile"]
   ["permuted" "vectors:stat" "compile"]
   ["producer" "vectors:stat" "compile"]
   ["base" "vectors:native" "compile"]
   ["base" "vectors:app" "compile"]
   ["base" "vectors:check" "compile"]
   ["base" "vectors:check" "run"]])

(defn- rows [e]
  (let [table (t/read-file e table-path operation-timeout-ms)
        rows (mapv (fn [line] (split line "\t" -1)) (split-lines table))]
    (is (every? (fn [row] (= 5 (count row))) rows) (str table-row " has five columns"))
    (is (= vector-ids (mapv (fn [row] (subvec row 0 3)) rows))
        (str table-row " has its documented variant, label and action"))
    rows))

(defn- substitute [e c path old new]
  (let [before (t/read-file e (k/relative c path) operation-timeout-ms)
        after (replace before old new)]
    (is (not= before after) "the fixture has the text to be changed")
    (k/box e ["write" path after])))

(defn- plan-variant [e c variant lib-target labels row]
  (let [options ["--assume-output" (str "vectors:" lib-target) "libvec_lib.rlib" "0"
                 "blob,4,b3:8c9c9881805d1a847102d7a42e58b990d088dd88a84f7314d71c838107571f2b"
                 "--assume-output" "vectors:stat" "libvec_stat.a" "0"
                 "blob,4,b3:23cb6e2cef673ae06ea53be5341a710062d1ee5382de081a7af2fdae11d69715"
                 "--assume-output" "vectors:native" "libvec_z_native.a" "0"
                 "blob,4,b3:1873b248cb45ebd7c86523f0fa3122c890eb983d70545778ad063d8a57ee135a"]
        planned (k/plan e (assoc c :scratch vector-scratch) variant options labels operation-timeout-ms)
        run (get planned :run)]
    (is (= 0 (get run :exit)) (str row ": plan " variant ": " (get run :stderr)))
    planned))

(defn- action-path [plan label id]
  (let [[project target] (split label ":" 2)]
    (str (get plan :actions) "/" project "/" target "/" id ".action")))

(defn- check-plan-row [e c plans [variant label id hex key]]
  (let [row (str table-row ": " variant " " label " " id)]
    (k/with-row row
      (fn []
        (let [plan (get plans variant)
              path (action-path plan label id)
              lines (into #{} (split-lines (get-in plan [:run :stdout])))]
          (if (= id "run")
            (do
              (is (not (k/present? e path)) (str row ": no file"))
              (is (contains? lines (str "pending " label " run")) (str row ": pending LABEL run")))
            (do
              (is (= hex (t/read-bytes e (k/relative c path) operation-timeout-ms))
                  (str row ": the action has the bytes of the row"))
              (is (contains? lines (str "action " label " " id " " key))
                  (str row ": the plan has action LABEL ID KEY")))))))))

(defn- check-libraries [e plans]
  (let [label "vectors:stat"
        base (action-path (get plans "base") label "compile")
        reordered (action-path (get plans "reordered_libraries") label "compile")
        changed (action-path (get plans "changed_library") label "compile")]
    (k/with-row library-row
      (fn []
        (is (k/same-bytes? e base reordered) (str library-row ": reordered_libraries has the same bytes"))
        (is (not (k/same-bytes? e base changed)) (str library-row ": changed_library has other bytes"))))))

(defn- compile-key [plan label]
  (k/key-of (get plan :run) "action" label "compile"))

(defn- check-stable [e plans]
  (k/with-row stable-row
    (fn []
      (let [base (get plans "base")
            producer (get plans "producer")
            renamed (get plans "renamed")
            stat "vectors:stat"
            lib "vectors:lib"
            renamed-lib "vectors:renamed-lib"
            base-stat (action-path base stat "compile")
            old-lib (action-path producer lib "compile")
            new-lib (action-path renamed renamed-lib "compile")]
        (for [variant ["permuted" "producer" "renamed"]]
          (is (k/same-bytes? e base-stat (action-path (get plans variant) stat "compile"))
              (str stable-row ": " variant " retains the consumer's bytes")))
        (let [key (compile-key producer stat)]
          (is (and (some? key) (= key (compile-key renamed stat)))
              (str stable-row ": producer and renamed have the same consumer key")))
        (is (k/same-bytes? e old-lib new-lib) (str stable-row ": the renamed producer has the same bytes"))
        (let [key (compile-key producer lib)]
          (is (and (some? key) (= key (compile-key renamed renamed-lib)))
              (str stable-row ": the renamed producer has the same key")))
        (is (not (k/same-bytes? e (action-path base lib "compile") old-lib))
            (str stable-row ": the edited producer has other bytes than in base"))))))

(deftest plan [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row table-row (fn [] (k/vector-workspace e (k/start-case e "plan"))))
          workspace (get c :ws)
          catalog (str workspace "/toolchains.sexp")
          package (str workspace "/foundation/vectors")
          build-file (str package "/build.sexp")
          config (get c :config)
          stat ["vectors:stat"]
          expected (k/with-row table-row (fn [] (rows e)))
          _ (k/with-row table-row
              (fn [] (is (not (k/present? e vector-scratch)) "the vector scratch policy path is absent before planning")))
          base (step log "base"
                 (k/with-row table-row
                   (fn [] (plan-variant e c "base" "lib" ["vectors:app" "vectors:check"] table-row))))
          reordered (step log "reordered_libraries"
                      (k/with-row library-row
                        (fn []
                          (substitute e c catalog "(library optional \"Extra\") (library base \"Second\" \"First\")"
                                      "(library base \"First\" \"Second\") (library optional \"Extra\")")
                          (plan-variant e c "reordered_libraries" "lib" stat library-row))))
          changed (step log "changed_library"
                    (k/with-row library-row
                      (fn []
                        (substitute e c catalog "\"Extra\"" "\"NewExtra\"")
                        (let [planned (plan-variant e c "changed_library" "lib" stat library-row)]
                          (substitute e c catalog "\"NewExtra\"" "\"Extra\"")
                          planned))))
          permuted (step log "permuted"
                     (k/with-row stable-row
                       (fn []
                         (substitute e c build-file "(glob \"stat*.rs\") (glob \"data/**\")"
                                     "(glob \"data/**\") (glob \"stat*.rs\")")
                         (substitute e c config "environment PATH /nonexistent/bin\nenvironment LC_ALL C\n"
                                     "environment LC_ALL C\nenvironment PATH /nonexistent/bin\n")
                         (plan-variant e c "permuted" "lib" stat stable-row))))
          producer (step log "producer"
                     (k/with-row stable-row
                       (fn []
                         (k/box e ["append" (str package "/lib.rs") "// changed producer\n" "1"])
                         (plan-variant e c "producer" "lib" stat stable-row))))
          renamed (step log "renamed"
                    (k/with-row stable-row
                      (fn []
                        (substitute e c build-file "(deftarget lib\n" "(deftarget renamed-lib\n")
                        (substitute e c build-file ":links [lib]" ":links [renamed-lib]")
                        (substitute e c build-file "\"vectors:stat\" lib native" "\"vectors:stat\" renamed-lib native")
                        (plan-variant e c "renamed" "renamed-lib" stat stable-row))))
          plans {"base" base "reordered_libraries" reordered "changed_library" changed
                 "permuted" permuted "producer" producer "renamed" renamed}]
      (step log "known-answers"
        (for [row expected] (check-plan-row e c plans row))
        (k/with-row table-row
          (fn [] (is (not (k/present? e vector-scratch)) "the vector scratch policy path is absent after planning"))))
      (step log "control" (check-libraries e plans))
      (step log "stable" (check-stable e plans)))))

(deftest encoder [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "encoder"
      (let [row "inspector vectors prints, byte for byte, V/expected.tsv"]
        (k/with-row row
          (fn []
            (let [run (k/inspector e ["vectors" "store-tool/cas-test-tool" fixtures])]
              (is (= (t/read-file e table-path operation-timeout-ms) (get run :stdout)) row))))))))

(def key-prefix "686f6d656c61622d6275696c642d616374696f6e2d6b657900") ; homelab-build-action-key and NUL
(def reads-row "the inspector reads every vector")
(def key-row "the key is what the document says")
(def round-trip-row "nothing of an action is left unread")

(defn- decode-vector [e c ordinal [variant label id hex key]]
  (let [name (str variant " " label " " id)
        path (str (get c :dir) "/row-" ordinal ".action")
        dump (k/with-row (str reads-row ": " name)
               (fn []
                 (k/box e ["write-bytes" path hex])
                 (get (k/inspector e ["action" path]) :stdout)))]
    (k/with-row (str key-row ": " name)
      (fn []
        (let [input (str (get c :dir) "/key-input")]
          (k/box e ["write-bytes" input (str key-prefix hex)])
          (let [[_ _ digest] (split (k/reference e input) "," 3)]
            (is (= (str "b3:" key) digest) (str key-row ": " name))))))
    (k/with-row (str round-trip-row ": " name)
      (fn []
        (let [encoded (str path ".reencoded")]
          (k/inspector e ["reencode-action" path encoded])
          (is (k/same-bytes? e path encoded) (str round-trip-row ": " name)))))
    {:hex hex :dump dump}))

(def library-lines
  ["toolchain \"rust\""
   "toolchain-identity 22da67cb742ce73bb790ba6a080e4120681d71515e7f4d3d5f395a04d7806f9a"
   "runner blob,55,b3:8075d20e654a3f9543a460900288be87592a0aebae296e1580689f062db17ece"
   "platform \"x86_64-unknown-linux-gnu\""
   "policy local scratch-root \"/homelab-action-vector-scratch\""
   "steps 1"
   "step 0 program launcher"
   "step 0 cwd \"work\""
   "step 0 stdin null"
   "step 0 stdout \"stdout\""
   "step 0 stderr \"stderr\""
   "step 0 argv 9"
   "step 0 arg 0 atoms 1"
   "step 0 arg 0 atom literal \"--edition=2024\""
   "step 0 arg 1 atoms 1"
   "step 0 arg 1 atom literal \"--crate-name=vec_lib\""
   "step 0 arg 2 atoms 1"
   "step 0 arg 2 atom literal \"--crate-type=rlib\""
   "step 0 arg 3 atoms 1"
   "step 0 arg 3 atom literal \"--target=x86_64-unknown-linux-gnu\""
   "step 0 arg 4 atoms 1"
   "step 0 arg 4 atom literal \"-Copt-level=2\""
   "step 0 arg 5 atoms 1"
   "step 0 arg 5 atom literal \"-Cdebuginfo=0\""
   "step 0 arg 6 atoms 1"
   "step 0 arg 6 atom mount \"work/lib.rs\""
   "step 0 arg 7 atoms 1"
   "step 0 arg 7 atom literal \"-o\""
   "step 0 arg 8 atoms 1"
   "step 0 arg 8 atom output \"libvec_lib.rlib\""
   "environment 2"
   "variable \"LC_ALL\" \"C\""
   "variable \"PATH\" \"/nonexistent/bin\""
   "inputs 1"
   "inputs file \"work/lib.rs\" executable 0 ref blob,33,b3:bd96667b3d816c356859e8c7a5684c1af1a0309302540a4e5d43eee8a243ac62"
   "consumed 0"
   "outputs 1"
   "output \"libvec_lib.rlib\" kind opaque \"rust\" \"rlib\" role \"vec_lib\" abi absent executable 0 source file \"out/libvec_lib.rlib\""])

; The old field check also read the pending run vector's mounted program and captures.
(def run-lines
  ["step 0 program mounted \"test\""
   "step 0 stdout \"out/stdout\""
   "step 0 stderr \"out/stderr\""
   "output \"stderr\" kind log role \"stderr\" abi absent executable 0 source stderr 0"
   "output \"stdout\" kind log role \"stdout\" abi absent executable 0 source stdout 0"])

(defn- range-hex [hex offset size]
  (subs hex (* 2 offset) (* 2 (+ offset size))))

(defn- replace-bytes [hex offset size replacement]
  (str (subs hex 0 (* 2 offset)) replacement (subs hex (* 2 (+ offset size)))))

(defn- reorder-pair [hex offset first-size second-size]
  (replace-bytes hex offset (+ first-size second-size)
                 (str (range-hex hex (+ offset first-size) second-size) (range-hex hex offset first-size))))

(defn- bad-actions [lib stat]
  ; formats.md's base lib field table puts the steps count at 151 and the first atom at
  ; 151 + 4 (count) + 1 (launcher) + 4 (argv count) + 4 (atom count). The environment
  ; entries start at 408 + 4; LC_ALL and PATH occupy 15 and 28 bytes respectively.
  ; The stat fixture's inputs count is at 609; the first two path strings are 19 and
  ; 23 bytes including their length. Each is followed by a flag and a 42-byte reference.
  (let [first-variable 412
        first-input 613
        variable (range-hex lib first-variable 15)]
    [["truncated" (subs lib 0 (- (count lib) 2)) "truncated output file"]
     ["trailing" (str lib "00") "trailing bytes"]
     ["version" (replace-bytes lib 5 1 "01") "expected Action v2 header"]
     ["unknown" (replace-bytes lib 164 1 "ff") "unknown argument atom tag"]
     ["empty-steps" (replace-bytes lib 151 4 "00000000") "empty step list"]
     ["unsorted-environment" (reorder-pair lib first-variable 15 28) "environment not strictly sorted by name"]
     ["duplicate-environment" (replace-bytes lib first-variable 43 (str variable variable)) "environment not strictly sorted by name"]
     ["unsorted-inputs" (reorder-pair stat first-input 62 66) "inputs not strictly sorted by path"]
     ["executable-flag" (replace-bytes stat (+ first-input 19) 1 "02") "unknown executable flag"]]))

(defn- inspector-action [e path]
  (t/run e (assoc t/plain-fields :arguments ["tools/inspector" "action" path]) operation-timeout-ms))

(defn- check-refusals [e c lib stat]
  (for [[name hex reason] (bad-actions lib stat)]
    (let [row (str refusal-row ": " name)]
      (k/with-row row
        (fn []
          (let [path (str (get c :dir) "/" name ".action")]
            (k/box e ["write-bytes" path hex])
            (let [run (inspector-action e path)]
              (is (= [1 "" (str "inspector: " path ": " reason "\n")]
                     [(get run :exit) (get run :stdout) (get run :stderr)])
                  (str row ": " (get run :stderr))))))))))

(deftest decoded [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row reads-row (fn [] (k/start-case e "decoded")))
          expected (k/with-row table-row (fn [] (rows e)))
          vectors (step log "round-trip"
                    (into {}
                          (map-indexed (fn [i row] [(subvec row 0 3) (decode-vector e c i row)]) expected)))
          lib (get vectors ["base" "vectors:lib" "compile"])
          stat (get vectors ["base" "vectors:stat" "compile"])
          run (get vectors ["base" "vectors:check" "run"])]
      (step log "fields"
        (k/with-row fields-row
          (fn []
            (is (= (apply str (map (fn [line] (str line "\n")) library-lines)) (get lib :dump))
                (str fields-row ": base vectors:lib compile"))
            (let [actual (into #{} (split-lines (get run :dump)))]
              (for [line run-lines]
                (is (contains? actual line) (str fields-row ": base vectors:check run: " line)))))))
      (step log "control" (check-refusals e c (get lib :hex) (get stat :hex))))))
