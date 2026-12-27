(ns build.case.ocaml-discovery
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [join replace-first split split-lines trim trim-newline]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def library "ocaml-witness:library")
(def peer "ocaml-witness:peer")
(def discover "discover")
(def compiler-args
  ["-depend" "-modules" "work/a.ml" "work/a.mli" "work/b.ml" "work/c.ml"
   "work/internal/types.ml"])
(def expected-records
  [["work/a.ml" ["Types"]] ["work/a.mli" ["Types"]] ["work/b.ml" ["A" "Peer"]]
   ["work/c.ml" ["B" "List" "Unix"]] ["work/internal/types.ml" []]])

(defn- build [e c tag]
  (k/build e c tag [] [library] k/build-timeout-ms))

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- change [e c file before after]
  (let [path (str (get c :project) "/" file)
        original (text e c path)
        changed (replace-first original before after)]
    (is (not= original changed) (str "the witness contains " before))
    (k/box e ["write" path changed])))

(defn- records [report]
  (sort-by first (map (fn [line]
                       (let [[file names] (split line ":" 2)]
                         [file (vec (sort (remove (fn [name] (= name ""))
                                                  (split (trim names) " " -1))))]))
                     (split-lines report))))

(defn- plan [e c tag options]
  (k/plan e c tag options [library] operation-timeout-ms))

(defn- assumptions [c library-reference peer-reference]
  ["--store" (get c :store)
   "--assume-report" library discover library-reference
   "--assume-report" peer discover peer-reference])

(defn- line? [run line]
  (contains? (into #{} (split-lines (get run :stdout))) line))

(defn- report-reference [e c key row]
  (is (some? key) (str row ": the discovery key is present"))
  (let [lines (split-lines (get (k/inspector e ["index-entry" (k/entry-path c key)]) :stdout))
        [verb file mode reference] (split (or (second lines) "") " " 4)
        kind (first (split (or reference "") "," 3))]
    (is (and (= 3 (count lines)) (= (str "key " key) (first lines))
             (= ["output" "modules.dep" "plain" "blob"] [verb file mode kind]))
        (str row ": the entry has that key and one plain modules.dep blob"))
    reference))

(defn- store-tool [e arguments]
  (t/succeeded
    (t/run e (assoc t/plain-fields :arguments (into ["store-tool/cas-test-tool"] arguments))
           operation-timeout-ms)))

(defn- u64-hex [number]
  (let [digits "0123456789abcdef"]
    (loop [left number remaining 8 result ""]
      (if (= remaining 0)
        result
        (let [byte (rem left 256)
              high (quot byte 16)
              low (rem byte 16)]
          (recur (quot left 256) (dec remaining)
                 (str result (subs digits high (inc high)) (subs digits low (inc low)))))))))

(defn- incomplete-report [report]
  (str (join "\n" (remove (fn [line] (= "work/c.ml" (first (split line ":" 2))))
                         (split-lines report)))
       "\n"))

(defn- install-entry [e c key incomplete]
  (let [dir (get c :dir)
        report (str dir "/incomplete")
        entry-body (str dir "/entry-body")
        replacement (str dir "/replacement")
        entry (k/entry-path c key)
        _ (k/box e ["write" report incomplete])
        reference (trim-newline (get (store-tool e ["put-blob" (get c :store) report]) :stdout))
        [_ _ id] (split reference "," 3)
        size (count incomplete)]
    ; ASCII report; its number of characters is its byte length.
    (is (= reference (str "blob," size "," id)) "malformed: the incomplete report is a blob of its size")
    ; HBLD, index-entry v1, key, one result, 11-byte name, plain, blob, size, b3, digest.
    (let [body (str "48424c440401" key "010000000b0000006d6f64756c65732e6465700001"
                    (u64-hex size) "01" (subs id 3))
          _ (k/box e ["write-bytes" entry-body body])
          ; reference hashes the entry body with the store test tool in a disposable store.
          checksum (subs (last (split (k/reference e entry-body) "," 3)) 3)]
      (k/box e ["write-bytes" replacement (str body checksum)])
      (k/box e ["replace" replacement entry])
      (is (= (str "key " key "\noutput modules.dep plain " reference "\nchecksum " checksum "\n")
             (get (k/inspector e ["index-entry" entry]) :stdout))
          "malformed: inspector index-entry reads the entry, with that key and that reference"))))

(deftest sources [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "sources"
      (k/with-row "sources: status 1; no request"
        (fn []
          (let [c (k/ocaml-witness e "sources")]
            (change e c "build.sexp" ":refer [deftarget]" ":refer [deftarget glob]")
            (change e c "build.sexp" ":srcs [\"peer.ml\"]" ":srcs (glob \"peer.ml\")")
            (let [built (build e c "sources")]
              (is (= 1 (get-in built [:run :exit])) "sources: status 1")
              (is (empty? (get built :requests)) "sources: no request"))))))))

(deftest reports [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "oracle: five records" (fn [] (k/ocaml-witness e "reports")))
          oracle (str (get c :dir) "/oracle")
          oracle-report (str oracle "/report")
          cached-report (str (get c :dir) "/cached-report")
          report
          (step log "oracle"
            (k/with-row "oracle: five records, work/FILE: and names"
              (fn []
                (k/box e ["mkdir" oracle])
                (k/box e ["copy" (get c :project) (str oracle "/work")])
                (let [run (t/succeeded
                            (t/run e {:arguments (into [(str (k/pinned-root e) "/ocaml/run.sh")]
                                                      compiler-args)
                                      :directory (k/relative c oracle)
                                      :environment (k/action-environment e c) :input nil}
                                   k/build-timeout-ms))
                      report (get run :stdout)]
                  (is (= expected-records (records report))
                      "oracle: five records, work/FILE: and the expected sorted names")
                  (k/box e ["write" oracle-report report])
                  report))))
          planned-key
          (step log "pending"
            (k/with-row "pending: status 0; no launch; pending and action for library discover"
              (fn []
                (let [before (k/launch-count e c)
                      run (get (plan e c "pending" []) :run)
                      key (k/key-of run "action" library discover)]
                  (is (= 0 (get run :exit)) (str "pending: status 0: " (get run :stderr)))
                  (is (= before (k/launch-count e c)) "pending: no launch")
                  (is (line? run (str "pending " library " " discover)) "pending: the line pending L discover")
                  (is (some? key) "pending: an action line for L discover")
                  key))))
          [reference peer-reference]
          (step log "cold"
            (k/with-row "cold: status 0; two ocaml-depend requests and the bytes of the oracle report"
              (fn []
                (let [built (build e c "cold")
                      run (get built :run)
                      key (k/key-of run "executed" library discover)]
                  (is (= 0 (get run :exit)) (str "cold: status 0: " (get run :stderr)))
                  (is (= 2 (k/requests-of-kind built "ocaml-depend")) "cold: two requests of kind ocaml-depend")
                  (is (= planned-key key) "cold: the key executed for L discover is the key of the plan")
                  (let [reference (report-reference e c key "cold")
                        peer-reference (report-reference e c (k/key-of run "executed" peer discover) "cold")
                        object (store-tool e ["read" (get c :store) reference])]
                    (k/box e ["write" cached-report (get object :stdout)])
                    (is (k/same-bytes? e oracle-report cached-report)
                        "cold: modules.dep has the bytes of the oracle report")
                    (is (not (k/present? e (str (get built :out) "/ocaml-witness/library/modules.dep")))
                        "cold: modules.dep is absent from the output; the report is internal")
                    [reference peer-reference])))))
          warm
          (step log "warm"
            (k/with-row "warm: status 0; no request; L discover hit under the same key"
              (fn []
                (let [built (build e c "warm")
                      run (get built :run)]
                  (is (= 0 (get run :exit)) "warm: status 0")
                  (is (empty? (get built :requests)) "warm: no request")
                  (is (= planned-key (k/key-of run "hit" library discover))
                      "warm: L discover hit under the same key")
                  built))))
          options (assumptions c reference peer-reference)]
      (step log "control"
        (k/with-row "control: the bytes differ"
          (fn []
            (let [changed (str oracle "/changed")]
              (k/box e ["copy" oracle-report changed])
              (k/box e ["patch" changed (str (dec (count report)))
                        (if (= " " (subs report (dec (count report)))) "0a" "20")])
              (is (not (k/same-bytes? e changed cached-report)) "control: the bytes differ")
              (is (not= expected-records (records (incomplete-report report)))
                  "control: the oracle record comparison refuses the report without work/c.ml")
              (is (= 0 (k/requests-of-kind warm "ocaml-depend"))
                  "control: the warm trace has no ocaml-depend request")
              (is (not (line? (get warm :run) (str "pending " library " " discover)))
                  "control: a warm build has no pending L discover line")))))
      (step log "assumed"
        (k/with-row "assumed: status 0; an action for PEER ml-peer; pending L ml-b; no launch"
          (fn []
            (let [before (k/launch-count e c)
                  run (get (plan e c "assumed" options) :run)]
              (is (= 0 (get run :exit)) (str "assumed: status 0: " (get run :stderr)))
              (is (some? (k/key-of run "action" peer "ml-peer")) "assumed: an action line for PEER ml-peer")
              (is (line? run (str "pending " library " ml-b")) "assumed: the line pending L ml-b")
              (is (= before (k/launch-count e c)) "assumed: no launch")))))
      (step log "undeclared-unix"
        (k/with-row "undeclared-unix: status 1; Unix requires an explicit library; no launch"
          (fn []
            (let [manifest (str (get c :project) "/build.sexp")
                  original (text e c manifest)
                  before (k/launch-count e c)]
              (try
                (change e c "build.sexp" ":stdlib-libraries [\"unix\"]" ":stdlib-libraries []")
                (let [run (get (plan e c "undeclared-unix" options) :run)]
                  (is (= 1 (get run :exit)) "undeclared-unix: status 1")
                  (is (= (str "error discovery " library " discover/modules.dep: c.ml: "
                              "OCaml module Unix requires \"unix\" in #:stdlib-libraries\n")
                         (get run :stderr))
                      "undeclared-unix: the line names the missing unix declaration")
                  (is (= before (k/launch-count e c)) "undeclared-unix: no launch"))
                (finally (k/box e ["write" manifest original])))))))
      (let [body-key
            (step log "body"
              (k/with-row "body: status 0; one ocaml-depend request; a new key with the same reference"
                (fn []
                  (change e c "a.ml" "let x = 1" "let x = 17")
                  (let [built (build e c "body")
                        run (get built :run)
                        key (k/key-of run "executed" library discover)]
                    (is (= 0 (get run :exit)) "body: status 0")
                    (is (= 1 (k/requests-of-kind built "ocaml-depend")) "body: one request of kind ocaml-depend")
                    (is (and (some? key) (not= key planned-key)) "body: L discover executed under another key")
                    (is (= reference (report-reference e c key "body")) "body: its entry has the same reference")
                    key))))]
        (step log "malformed"
          (k/with-row "malformed: inspector index-entry reads the entry; status 1; no request; nothing under output"
            (fn []
              (install-entry e c body-key (incomplete-report report))
              (let [built (build e c "malformed")
                    run (get built :run)
                    out (get built :out)]
                (is (= 1 (get run :exit)) "malformed: status 1")
                (is (empty? (get built :requests)) "malformed: no request")
                (is (= (str "error discovery " library " discover/modules.dep: "
                            "malformed OCaml report: missing record for c.ml\n")
                       (get run :stderr))
                    "malformed: the line names the missing record for c.ml")
                (is (contains? #{[[out "absent"]] [[out "directory"]]} (k/listing e [out]))
                    "malformed: nothing under its output"))))))
      (step log "oversized"
        (k/with-row "oversized: status 1; report exceeds 1 MiB; oversized.actions is absent"
          (fn []
            (let [oversized (str "blob,18446744073709551615," (last (split reference "," 3)))
                  planned (plan e c "oversized" (assumptions c oversized peer-reference))
                  run (get planned :run)]
              (is (= 1 (get run :exit)) "oversized: status 1")
              (is (= (str "error discovery " library " discover/modules.dep: report exceeds 1 MiB\n")
                     (get run :stderr))
                  "oversized: the line says report exceeds 1 MiB")
              (is (not (k/present? e (get planned :actions))) "oversized: oversized.actions is absent"))))))))

(deftest refused [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "unknown: status 1" (fn [] (k/ocaml-witness e "refused")))
          project (get c :project)]
      (step log "unknown"
        (k/with-row "unknown: status 1; the line names Unknown_module"
          (fn []
            (let [path (str project "/c.ml")
                  original (text e c path)]
              (try
                (k/box e ["append" path "let invalid = Unknown_module.x\n" "1"])
                (let [run (get (build e c "unknown") :run)]
                  (is (= 1 (get run :exit)) "unknown: status 1")
                  (is (= (str "error discovery " library
                              " discover/modules.dep: c.ml: unknown OCaml module Unknown_module\n")
                         (get run :stderr))
                      "unknown: the line names Unknown_module and c.ml"))
                (finally (k/box e ["write" path original])))))))
      (step log "cycle"
        (k/with-row "cycle: status 1; the line names the dependency cycle"
          (fn []
            (k/box e ["append" (str project "/b.ml") "let cycle () = C.use ()\n" "1"])
            (let [run (get (build e c "cycle") :run)]
              (is (= 1 (get run :exit)) "cycle: status 1")
              (is (= (str "error discovery " library
                          " discover/modules.dep: OCaml module dependency cycle: b.ml -> c.ml -> b.ml\n")
                     (get run :stderr))
                  "cycle: the line names the dependency cycle b.ml -> c.ml -> b.ml")))))
      (step log "collision"
        (k/with-row "collision: status 1; no request; the line names both definitions of A"
          (fn []
            (k/box e ["copy" (str project "/a.ml") (str project "/internal/A.ml")])
            (change e c "build.sexp" "\"a.ml\" \"b.ml\"" "\"a.ml\" \"internal/A.ml\" \"b.ml\"")
            (let [built (build e c "collision")
                  run (get built :run)]
              (is (= 1 (get run :exit)) "collision: status 1")
              (is (empty? (get built :requests)) "collision: no request")
              (is (= (str "error graph " library ": OCaml module A is defined by both a and internal/A\n")
                     (get run :stderr))
                  "collision: the line names both definitions of A"))))))))
