(ns build.case.artifacts
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def witness "build-testkit:witness")
(def reader ["--consumer" "artifact-reader"])
(def alpha ["artifact-owner:alpha"])
(def compile-timeout 180000)

(defn- status [row expected run]
  (is (= expected (get run :exit))
      (str row ": status " expected ": " (get run :stderr))))

(defn- diagnostic [row expected run]
  (is (= expected (k/diagnostic run)) (str row ": exact diagnostic")))

(defn- witness-report [e out]
  (let [base (str out "/build-testkit/witness/")
        files [["ld-linux-x86-64.so.2" "opaque \"ocaml\" \"distribution-runtime\"" "ld-linux-x86-64.so.2" 1 []]
               ["libc.so.6" "opaque \"ocaml\" \"distribution-runtime\"" "libc.so.6" 0 []]
               ["libm.so.6" "opaque \"ocaml\" \"distribution-runtime\"" "libm.so.6" 0 []]
               ["witness" "executable" "witness" 1
                ["beside \"ld-linux-x86-64.so.2\"" "beside \"libc.so.6\"" "beside \"libm.so.6\""
                 "beside \"witness-real\"" "capability \"posix-shell\" \"/bin/sh\""]]
               ["witness-real" "opaque \"ocaml\" \"distribution-elf\"" "witness" 0 []]]]
    (into ["consumer \"build-systemtest\"" "targets 1"
           "target \"build-testkit:witness\" producer \"ocaml\" \"x86_64-unknown-linux-gnu\"" "artifacts 5"]
          (mapcat (fn [[file kind role flag requirements]]
                    (into [(str "artifact " (pr-str file) " kind " kind " role " (pr-str role)
                                " abi absent executable " flag " ref " (k/reference e (str base file)))
                           (str "requirements " (count requirements))]
                          requirements))
                  files))))

(defn- replace-last-byte [e c path]
  (let [hex (t/read-bytes e (k/relative c path) operation-timeout-ms)
        end (- (count hex) 2)
        byte (if (= "00" (subs hex end)) "01" "00")]
    (k/box e ["patch" path (str (quot end 2)) byte])))

(deftest distribution [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "first: status 0; W link executed"
              (fn []
                (let [c (k/pinned-toolchains e (k/start-case e "distribution") ["ocaml"])]
                  (k/create-store e c)
                  c)))
          consumer ["--consumer" "build-systemtest"]
          first-report
          (step log "first"
            (k/with-row "first: W link executed; the inspector reads the report"
              (fn []
                (let [{:keys [run report]} (k/artifacts e c "first" consumer [witness] compile-timeout)
                      actions (vec (k/actions run))]
                  (status "first" 0 run)
                  (is (some (fn [[verb label action _]] (= ["executed" witness "link"] [verb label action])) actions)
                      "first: W link executed")
                  (is (every? (fn [[verb label _ _]] (= ["executed" witness] [verb label])) actions)
                      "first: the only target executed is build-testkit:witness")
                  (is (not-any? (fn [line] (= "output" (first (split line " " 2))))
                                (split-lines (get run :stdout)))
                      "first: no line of standard output starts with output")
                  {:path report :lines (k/report e report) :keys (vec (sort (map rest actions)))}))))
          path (get first-report :path)]
      (step log "second"
        (k/with-row "second: status 0; no request; the two reports have the same bytes"
          (fn []
            (let [{:keys [run report requests]} (k/artifacts e c "second" consumer [witness] compile-timeout)]
              (status "second" 0 run)
              (is (= [] requests) "second: no request")
              (is (k/same-bytes? e path report) "second: the two reports have the same bytes")))))
      (let [out (step log "restored"
                  (k/with-row "restored: its hit lines have the labels, the actions and the keys of first"
                    (fn []
                      (let [{:keys [run requests out]} (k/build e c "restored" [] [witness] compile-timeout)
                            actions (k/actions run)]
                        (status "restored" 0 run)
                        (is (= [] requests) "restored: no request")
                        (is (and (every? (fn [[verb]] (= "hit" verb)) actions)
                                 (= (get first-report :keys) (vec (sort (map rest actions)))))
                            "restored: its hit lines have the labels, the actions and the keys of first")
                        out))))]
        (step log "control"
          (k/with-row "control: same-bytes? says no of the two"
            (fn []
              (let [changed (str (get c :dir) "/changed.report")
                    trailing (str (get c :dir) "/trailing.report")]
                (k/box e ["copy" path changed])
                (replace-last-byte e c changed)
                (is (not (k/same-bytes? e path changed)) "control: same-bytes? says no of the two")
                (k/box e ["copy" path trailing])
                (k/box e ["append-bytes" trailing "00" "1"])
                (is (thrown? :test/failure (k/report e trailing))
                    "control: the inspector refuses a report with a trailing byte")))))
        (step log "lines"
          (k/with-row "lines: each artifact has the reference of its restored file"
            (fn []
              (is (= (witness-report e out) (get first-report :lines))
                  "lines: five artifacts in order with the exact kinds, roles, flags, requirements and restored references"))))))))

(defn- create-project [e c path declaration]
  (let [dir (str (get c :ws) "/" path)]
    (k/together e [["mkdir" dir] ["write" (str dir "/build.sexp") declaration]] operation-timeout-ms)
    dir))

(def header-name "a \"é.h")
(def escaped-header "\"a \\\"\\xc3\\xa9.h\"")

(defn- consumer-workspace [e]
  (let [c (k/start-case e "consumer")
        owner (create-project e c "system/artifact-owner"
                (str "(ns build {:project \"artifact-owner\" :product \"sample\"}\n"
                     "  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))\n"
                     "(deftarget ^{:export :public} zeta\n"
                     "  (files {:kind :c-header :role \"headers\" :srcs [\"headers/z.h\" \"headers/a \\\"é.h\"]}))\n"
                     "(deftarget ^{:export :public} alpha\n"
                     "  (files {:kind :c-header :role \"headers\" :srcs [\"headers/a \\\"é.h\"]}))\n"
                     "(deftarget ^{:export :product} sibling\n"
                     "  (files {:kind :c-header :role \"headers\" :srcs [\"headers/z.h\"]}))\n"
                     "(deftarget private\n"
                     "  (files {:kind :c-header :role \"headers\" :srcs [\"headers/z.h\"]}))\n"))
        headers (str owner "/headers")
        a (str headers "/" header-name)
        z (str headers "/z.h")]
    (create-project e c "system/artifact-reader" "(ns build {:project \"artifact-reader\" :product \"sample\"})\n")
    (create-project e c "system/other-reader" "(ns build {:project \"other-reader\" :product \"reader-system\"})\n")
    (create-project e c "foundation/lower-reader" "(ns build {:project \"lower-reader\" :product \"reader\"})\n")
    (k/together e [["mkdir" headers] ["write" a "A\n"] ["write" z "Z\n"]] operation-timeout-ms)
    (k/write-config-without-toolchains e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000 :namespaces :fixture})
    (k/create-store e c)
    (assoc c :header-a a :header-z z)))

(defn- header-line [quoted-name ref]
  (str "artifact " quoted-name " kind opaque \"c\" \"header\" role \"headers\" abi \"c\" executable 0 ref " ref))

(defn- sorted-headers [e c]
  (let [labels ["artifact-owner:zeta" "artifact-owner:sibling" "artifact-owner:alpha" "artifact-owner:zeta"]
        {:keys [run report requests]} (k/artifacts e c "sorted" reader labels operation-timeout-ms)
        a (k/reference e (get c :header-a))
        z (k/reference e (get c :header-z))
        a-line (header-line escaped-header a)
        z-line (header-line "\"z.h\"" z)]
    (status "sorted" 0 run)
    (is (= [] requests) "sorted: no request")
    (is (= ["consumer \"artifact-reader\"" "targets 3"
            "target \"artifact-owner:alpha\" producer none" "artifacts 1" a-line "requirements 0"
            "target \"artifact-owner:sibling\" producer none" "artifacts 1" z-line "requirements 0"
            "target \"artifact-owner:zeta\" producer none" "artifacts 2" a-line "requirements 0" z-line "requirements 0"]
           (k/report e report))
        "sorted: the report has three targets, alpha, sibling, zeta, with their ordered source artifacts")
    (for [[ref expected] [[a "A\n"] [z "Z\n"]]]
      (let [read (t/run e (assoc t/plain-fields :arguments ["store-tool/cas-test-tool" "read" (get c :store) ref])
                        operation-timeout-ms)]
        (status "sorted: the test tool reads each of the two references in the store" 0 read)
        (is (= expected (get read :stdout)) "sorted: the stored source has the reported bytes")))))

(defn- trace-path [c tag] (str (get c :traces) "/" tag ".trace"))
(defn- report-path [c tag] (str (get c :dir) "/" tag ".report"))

(defn- layout-command [c tag changes]
  (let [[verb & options] (k/artifacts-command c tag reader [] nil)]
    (into (into [verb]
                (mapcat (fn [[flag operand]] [flag (get changes flag operand)])
                        (partition 2 options)))
          alpha)))

(defn- absent-paths [e paths row]
  (is (= (mapv (fn [path] [path "absent"]) paths) (k/listing e paths)) row))

(defn- emit-paths [e {:keys [dir ws store index] :as c}]
  (let [missing-index (str dir "/index-that-does-not-exist")
        missing-store (str dir "/store-that-does-not-exist")
        outer (str dir "/outer")
        outer-index (str outer "/index")
        occupied (str dir "/occupied")
        in-ws (str ws "/report")
        index-link (str dir "/index-link")
        store-link (str dir "/store-link")
        occupied-link (str dir "/occupied-link")
        trace-in-store (str store "/trace-report")]
    (is (= "file" (first (split (second (first (k/listing e [(str index "/format")]))) " " 2)))
        "emit-paths: sorted left an existing index")
    (k/together e [["link" index index-link] ["link" store store-link]
                   ["write" occupied "kept\n"] ["link" occupied occupied-link]] operation-timeout-ms)
    (k/keep-tree e store)
    (k/keep-tree e index)
    (let [attempted
          (for [[problem emit changes message]
                [["absent-index" (str missing-index "/format") {"--index" missing-index}
                  (str "--emit " missing-index "/format overlaps --index " missing-index)]
                 ["present-index" (str index "/format") {} (str "--emit " index "/format overlaps --index " index)]
                 ["store" (str store "/new-report") {} (str "--emit " store "/new-report overlaps --store " store)]
                 ["index-alias" (str index-link "/aliased-report") {}
                  (str "--emit " index "/aliased-report overlaps --index " index)]
                 ["store-before-index" (str store "/conflicting-report") {"--index" store}
                  (str "--emit " store "/conflicting-report overlaps --store " store)]
                 ["trace-before-store" trace-in-store {"--trace" trace-in-store}
                  (str "--emit " trace-in-store " is the file of --trace")]
                 ["absent-store" (str missing-store "/new-report") {"--store" missing-store}
                  (str "--emit " missing-store "/new-report overlaps --store " missing-store)]
                 ["store-alias" (str store "/report-behind-alias") {"--store" store-link}
                  (str "--emit " store "/report-behind-alias overlaps --store " store)]
                 ["contains-absent-index" outer {"--index" outer-index}
                  (str "--emit " outer " overlaps --index " outer-index)]
                 ["workspace" in-ws {} (str in-ws " must lie outside the workspace")]
                 ["existing-file" occupied {} (str occupied " already exists")]
                 ["existing-symlink" occupied-link {} (str occupied " already exists")]]]
            (k/with-row (str "emit-paths: " problem)
              (fn []
                (let [scratch (str dir "/" problem ".scratch")
                      trace (get changes "--trace" (trace-path c problem))
                      options (assoc changes "--scratch" scratch "--emit" emit)
                      run (k/engine e c (layout-command c problem options) operation-timeout-ms)]
                  (status (str "emit-paths: " problem) 2 run)
                  (diagnostic (str "emit-paths: " problem) (str "error usage " message) run)
                  (absent-paths e [scratch trace] (str "emit-paths: " problem ": neither its scratch nor its trace is there"))
                  problem))))]
      (is (= 12 (count attempted)) "emit-paths: the twelve commands"))
    (absent-paths e [missing-index missing-store outer in-ws] "emit-paths: the absent paths remain absent")
    (is (= "kept\n" (t/read-file e (k/relative c occupied) operation-timeout-ms))
        "emit-paths: DIR/occupied has its bytes")
    (is (k/kept? e store) "emit-paths: the store is the same tree")
    (is (k/kept? e index) "emit-paths: the index is the same tree")))

(defn- check-refusal [e c tag row expected run]
  (status row expected run)
  (absent-paths e [(report-path c tag)] (str row ": R is absent"))
  (is (= [] (k/trace-requests e c (trace-path c tag))) (str row ": no request")))

(defn- refused [e c]
  (let [attempted
        (for [[tag consumer labels message]
              [["unknown-consumer" "absent" alpha "unknown consumer project absent"]
               ["unknown-project" "artifact-reader" ["absent:alpha"]
                "consumer artifact-reader: unknown project absent in absent:alpha"]
               ["unknown-target" "artifact-reader" ["artifact-owner:absent"]
                "consumer artifact-reader: unknown target artifact-owner:absent"]
               ["private" "artifact-reader" ["artifact-owner:private"]
                "consumer artifact-reader: dependency artifact-owner:private is not exported"]
               ["product" "other-reader" ["artifact-owner:sibling"]
                "consumer other-reader: dependency artifact-owner:sibling has product visibility (sample, not reader-system)"]
               ["layer" "lower-reader" alpha
                "consumer lower-reader: dependency artifact-owner:alpha is in a higher layer (system/artifact-owner)"]
               ["first-label" "artifact-reader" ["artifact-owner:private" "absent:alpha"]
                "consumer artifact-reader: unknown project absent in absent:alpha"]]]
          (let [row (str "refused: " tag)]
            (k/with-row row
              (fn []
                (let [run (k/engine e c (k/artifacts-command c tag ["--consumer" consumer] labels nil) operation-timeout-ms)]
                  (check-refusal e c tag row 1 run)
                  (diagnostic row (str "error graph " message) run)
                  tag)))))]
    (is (= 7 (count attempted)) "refused: the seven commands")))

(defn- command-line [e c]
  (let [attempted
        (for [[tag without consumer labels expected]
              (concat
                (map (fn [flag] [(str "omit-" flag) (str "--" flag) reader alpha nil])
                     ["config" "workspace" "store" "index" "scratch" "trace" "consumer" "emit"])
                [["omit-label" nil reader [] "error usage expected a target label"]
                 ["invalid-consumer" nil ["--consumer" "Bad"] alpha "error usage invalid consumer name"]])]
          (let [row (str "command-line: " tag)]
            (k/with-row row
              (fn []
                (let [run (k/engine e c (k/artifacts-command c tag consumer labels without) operation-timeout-ms)]
                  (check-refusal e c tag row 2 run)
                  (if expected
                    (diagnostic row expected run)
                    (is (= "usage" (k/error-code run)) (str row ": a usage error")))
                  tag)))))]
    (is (= 10 (count attempted)) "command-line: ten commands, each with a usage error")))

(defn- aliases [e {:keys [dir scratch traces] :as c}]
  (let [scratch-alias (str dir "/scratch-alias")
        traces-alias (str dir "/traces-alias")
        scratch-report (str scratch "/report")
        trace-report (trace-path c "trace-emit")]
    (k/together e [["link" scratch scratch-alias] ["link" traces traces-alias]] operation-timeout-ms)
    (for [[tag emit expected]
          [["scratch-emit" scratch-report (str "error usage --scratch " scratch " overlaps --emit " scratch-report)]
           ["trace-emit" trace-report (str "error usage --emit " trace-report " is the file of --trace")]
           ["scratch-alias" (str scratch-alias "/report") nil]
           ["trace-alias" (str traces-alias "/trace-alias.trace") nil]]]
      (let [row (str "aliases: " tag)]
        (k/with-row row
          (fn []
            (let [run (k/engine e c (layout-command c tag {"--emit" emit}) operation-timeout-ms)]
              (status row 2 run)
              (if expected
                (diagnostic row expected run)
                (is (= "usage" (k/error-code run)) (str row ": a usage error")))
              (absent-paths e [emit (trace-path c tag)] (str row ": nothing at --emit; no trace")))))))))

(defn- binary-project [e c path name target links source]
  (let [dir (create-project e c path
              (str "(ns build {:project " (pr-str name) " :product " (pr-str name) "}\n"
                   "  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-binary]]))\n"
                   "(deftarget " target "\n"
                   "  (rust-binary {:edition \"2024\" :optimize \"0\" :crate \"broken\""
                   " :flags [] :features [] :cfgs []"
                   " :root \"main.rs\" :srcs [\"main.rs\"] :links " (pr-str links)
                   " :output \"broken\"}))\n"))]
    (k/box e ["write" (str dir "/main.rs") source])))

(deftest consumer [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (step log "sorted"
              (k/with-row "sorted: the report has three targets"
                (fn []
                  (let [c (consumer-workspace e)]
                    (sorted-headers e c)
                    c))))]
      (step log "emit-paths"
        (k/with-row "emit-paths: the twelve commands" (fn [] (emit-paths e c))))
      (step log "control"
        (k/with-row "emit-paths: the tree judge refuses a changed mode"
          (fn []
            (let [tree (str (get c :dir) "/tree-control")]
              (k/box e ["mkdir" tree])
              (k/keep-tree e tree)
              (k/box e ["mode" "0700" tree])
              (is (not (k/kept? e tree)) "control: the tree judge refuses a changed mode")))))
      (step log "refused" (k/with-row "refused: the seven commands" (fn [] (refused e c))))
      (step log "command-line" (k/with-row "command-line: a usage error" (fn [] (command-line e c))))
      (step log "aliases" (k/with-row "aliases: nothing at --emit; no trace" (fn [] (aliases e c))))
      (step log "graph-first"
        (k/with-row "graph-first: the graph of the whole workspace is resolved before the consumer is looked at"
          (fn []
            (binary-project e c "foundation/graph-fault" "graph-fault" "broken" ["absent:target"] "fn main() {}\n")
             (let [tag "graph-first"
                   run (k/engine e c (k/artifacts-command c tag ["--consumer" "absent"] alpha nil) operation-timeout-ms)]
               (check-refusal e c tag tag 1 run)
               (diagnostic tag "error graph graph-fault:broken: unknown project absent in absent:target" run))))
        (let [row "graph-first: A cycle is of the graph too"]
          (k/with-row row
            (fn []
              (k/box e ["remove" (str (get c :ws) "/foundation/graph-fault")])
              (let [project
                    (create-project e c "foundation/cycle-fault"
                      (str "(ns build {:project \"cycle-fault\" :product \"cycle-fault\"}\n"
                           "  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-library]]))\n"
                           (apply str (for [[name other] [["one" "two"] ["two" "one"]]]
                                        (str "(deftarget " name " (rust-library {:edition \"2024\" :optimize \"0\" :crate "
                                             (pr-str name) " :flags [] :features [] :cfgs [] :root \"lib.rs\" :srcs [\"lib.rs\"]"
                                             " :links [\"cycle-fault:" other "\"]}))\n")))))
                    tag "graph-cycle"]
                (k/box e ["write" (str project "/lib.rs") "pub fn witness() {}\n"])
                (let [run (k/engine e c (k/artifacts-command c tag ["--consumer" "absent"] alpha nil)
                                    operation-timeout-ms)]
                  (check-refusal e c tag row 1 run)
                  (diagnostic row "error graph cycle in target graph" run))))))))))

(deftest action-failure [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [tag "action-failure"
          [c requests]
          (step log tag
            (k/with-row "action-failure: status 1; one request; R is absent"
              (fn []
                (let [c (k/start-case e tag)]
                  (binary-project e c "system/broken" "broken" "bad" []
                                  "compile_error!(\"intentional failure\");\nfn main() {}\n")
                  (k/stand-in-toolchain e c [])
                  (k/write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                                      :namespaces :fixture :toolchain-root (get c :toolchain)})
                  (k/create-store e c)
                  (let [{:keys [run report requests]} (k/artifacts e c tag ["--consumer" "broken"] ["broken:bad"]
                                                                 k/build-timeout-ms)]
                    (status tag 1 run)
                    (is (= 1 (count requests)) "action-failure: one request")
                    (absent-paths e [report] "action-failure: R is absent")
                    [c requests])))))]
      (step log "control"
        (k/with-row "control: the refusal trace judge sees the failed action's request"
          (fn []
            (is (= requests (k/trace-requests e c (trace-path c tag)))
                "control: the refusal trace judge sees the failed action's request")))))))
