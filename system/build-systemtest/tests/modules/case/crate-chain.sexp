(ns build.case.crate-chain
  (:require [build.case.test-stages :refer [executable-reference store-tool without-duration]]
            [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first split split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def target "--target=x86_64-unknown-linux-gnu")
(def optimize "-Copt-level=0")
(def direct-a "_outputs/a/liba.rlib")
(def direct-b "_outputs/b/libb.rlib")
(def direct-c "_outputs/c/libc.rlib")
(def transitive-a "_outputs/_transitive/a/liba.rlib")
(def transitive-b "_outputs/_transitive/b/libb.rlib")
(def c-files ["c.rs" direct-b transitive-a])
(def c-links ["--extern" "b=_outputs/b/libb.rlib"
              "-L" "dependency=_outputs/_transitive/a" "-L" "dependency=_outputs/b"])

(defn- start [e name fixture launcher-lines]
  (let [c (k/start-case e name)]
    (k/add-fixture e c fixture)
    (k/stand-in-toolchain e c (launcher-lines c))
    (k/write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                        :namespaces :fixture :toolchain-root (get c :toolchain)})
    (k/create-store e c)
    c))

(defn- build [e c tag labels]
  ; One cold command links both the application and the test, with separate linker caches.
  (k/build e c tag [] labels k/program-build-ms))

(defn- exited [run status row]
  (is (= status (get run :exit)) (str row ": " (get run :stderr))))

(defn- run-build [e c tag labels requests row]
  (let [built (build e c tag labels)]
    (exited (get built :run) 0 row)
    (is (= requests (count (get built :requests))) (str row ": expected " requests " requests"))
    built))

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- execute [e program]
  (t/run e (assoc t/plain-fields :arguments [program]) operation-timeout-ms))

(defn- substitute [e c path old new]
  (k/box e ["write" path (replace-first (text e c path) old new)]))

(defn- reproduce [e c oracle files arguments row]
  (exited (k/reproduce e c :uncounted oracle files arguments) 0 row))

(defn- check-crates [e c log result oracle]
  (let [action (str (get c :scratch) "/action")
        package (str (get c :ws) "/foundation/crate-chain")
        row "the features and the cfgs are arguments, in this order"]
    (step log "a"
      (k/with-row row
        (fn []
          (k/box e ["mkdir" (str oracle "/_outputs/a") (str oracle "/_outputs/b")
                    (str oracle "/_outputs/c") (str oracle "/_outputs/_transitive/a")
                    (str oracle "/_outputs/_transitive/b")])
          (for [file ["a.rs" "b.rs" "c.rs" "app.rs"]]
            (k/box e ["copy" (str package "/" file) (str oracle "/" file)]))
          (reproduce e c oracle ["a.rs"]
                     ["--edition=2018" "--crate-name=a" "--crate-type=rlib" target optimize
                      "--cfg" "feature=\"x\"" "--cfg" "mode=\"fixture\"" "--cfg" "special"
                      "a.rs" "-o" "../out/liba.rlib"] row)
          (k/box e ["copy" (str action "/out/liba.rlib") (str oracle "/" direct-a)])
          (k/box e ["copy" (str oracle "/" direct-a) (str oracle "/" transitive-a)])
          (is (k/same-bytes? e (str result "/a/liba.rlib") (str oracle "/" direct-a)) row))))
    (step log "b"
      (let [row "b has the same bytes as the independent library"]
        (k/with-row row
          (fn []
            (reproduce e c oracle ["b.rs" direct-a]
                       ["--edition=2021" "--crate-name=b" "--crate-type=rlib" target optimize
                        "--extern" "a=_outputs/a/liba.rlib" "-L" "dependency=_outputs/a"
                        "b.rs" "-o" "../out/libb.rlib"] row)
            (k/box e ["copy" (str action "/out/libb.rlib") (str oracle "/" direct-b)])
            (k/box e ["copy" (str oracle "/" direct-b) (str oracle "/" transitive-b)])
            (is (k/same-bytes? e (str result "/b/libb.rlib") (str oracle "/" direct-b)) row)))))
    (step log "c"
      (let [row "what a dependency links is mounted apart, and is on the search path alone"]
        (k/with-row row
          (fn []
            (reproduce e c oracle c-files
                       (vec (concat ["--edition=2024" "--crate-name=c" "--crate-type=rlib" target optimize]
                                    c-links ["c.rs" "-o" "../out/libc.rlib"])) row)
            (k/box e ["copy" (str action "/out/libc.rlib") (str oracle "/" direct-c)])
            (is (k/same-bytes? e (str result "/c/libc.rlib") (str oracle "/" direct-c)) row)))))
    (step log "app"
      (let [row "app has the same bytes; it exits with status 0 and prints 42"]
        (k/with-row row
          (fn []
            (let [restored (str result "/app/app")
                  independent (str action "/out/app")]
              (reproduce e c oracle ["app.rs" direct-c transitive-a transitive-b]
                         ["--edition=2024" "--crate-name=app" "--crate-type=bin" target optimize
                          "--extern" "c=_outputs/c/libc.rlib" "-L" "dependency=_outputs/_transitive/a"
                          "-L" "dependency=_outputs/_transitive/b" "-L" "dependency=_outputs/c"
                          "app.rs" "-o" "../out/app"] row)
              (is (k/same-bytes? e restored independent) row)
              (let [actual (execute e restored)
                    expected (execute e independent)]
                (exited actual 0 row)
                (exited expected 0 row)
                (is (= "42\n" (get expected :stdout) (get actual :stdout)) row)))))))))

(defn- check-test [e c cold result oracle]
  (let [row "the entry has one output, test, executable; the object has the bytes of the independent executable"
        action (str (get c :scratch) "/action")
        work (str action "/work")]
    (k/with-row row
      (fn []
        (let [key (k/key-of (get cold :run) "executed" "crate-chain:test" "compile")
              _ (is (some? key) (str row ": the test compilation executed"))
              reference (executable-reference e c key)
              object (store-tool e ["read" (get c :store) reference])
              independent-store (str (get c :dir) "/oracle-store")]
          (is (= (nth (split reference "," 3) 1) (str (get object :stdout-bytes)))
              (str row ": the object is whole in the store"))
          (exited (k/reproduce e c :pinned oracle c-files
                               (vec (concat [(str "-Clinker=" (get c :toolchain) "/link") "-Clinker-flavor=gcc"
                                             "--edition=2024" "--crate-name=c" "--test" target optimize]
                                            c-links ["c.rs" "-o" "../test"])))
                  0 row)
          (store-tool e ["create" independent-store "1" "b3" "none"])
          (let [reference-run (store-tool e ["put-blob" independent-store (str action "/test")])
                independent (first (split (get reference-run :stdout) "\n" 2))]
            (is (= reference independent) (str row ": the entry names those same bytes"))
            (is (k/same-bytes? e (k/object-path c reference)
                               (k/object-path (assoc c :store independent-store) independent))
                row)))))
    (let [row "the independent run exits with status 0; stdout is its stdout but for the duration, and stderr is equal"]
      (k/with-row row
        (fn []
          (k/box e ["remove" work])
          (k/box e ["mkdir" work])
          (let [run (t/run e {:arguments ["../test" "--test-threads=1"]
                              :directory (k/relative c work)
                              :environment (k/action-environment e c)
                              :input nil}
                           operation-timeout-ms)]
            (exited run 0 row)
            (is (= (without-duration (get run :stdout))
                   (without-duration (text e c (str result "/test/stdout"))))
                row)
            (is (= (get run :stderr) (text e c (str result "/test/stderr"))) row)))))))

(defn- assumed-output [built label name]
  (let [ref (k/reference-of built label name)]
    (is (some? ref) (str "the output line of " label " names " name))
    ["--assume-output" label name "0" ref]))

(defn- plan [e c tag options label row]
  (let [planned (k/plan e c tag options [label] operation-timeout-ms)]
    (exited (get planned :run) 0 row)
    planned))

(defn- check-offline [e c cold]
  (let [row "an output that is linked through another must be assumed too"]
    (k/with-row row
      (fn []
        (let [label "crate-chain:c"
              b (assumed-output cold "crate-chain:b" "libb.rlib")
              a (assumed-output cold "crate-chain:a" "liba.rlib")
              partial (plan e c "partial" b label row)]
          (is (some (fn [line] (= "pending crate-chain:c compile" line))
                    (split-lines (get-in partial [:run :stdout])))
              row)
          (let [complete (plan e c "complete" (into a b) label row)
                key (k/key-of (get cold :run) "executed" label "compile")]
            (is (and (some? key) (= key (k/key-of (get complete :run) "action" label "compile")))
                "the complete plan emits the key that cold executed")))))))

(defn- check-shared [e c]
  (let [row "an output that is reached twice is mounted once, where the direct link puts it"]
    (k/with-row row
      (fn []
        (substitute e c (str (get c :ws) "/foundation/crate-chain/build.sexp") ":links [b]}" ":links [a b]}")
        (run-build e c "shared" ["crate-chain:c"] 1 row)
        (let [work (str (get c :scratch) "/action/work/")
              direct (str work direct-a)
              inherited (str work transitive-a)
              [[_ direct-kind] [_ inherited-kind]] (k/listing e [direct inherited])
              [kind _ size] (split direct-kind " " 3)]
          (is (and (= kind "file") (some? size) (pos? (parse-number size))) row)
          (is (= "absent" inherited-kind) row))))))

(defn- check-byte-judge [e c result oracle]
  (let [row "the comparison says that the bytes differ"]
    (k/with-row row
      (fn []
        (let [copy (str (get c :dir) "/changed.rlib")]
          (k/box e ["copy" (str result "/a/liba.rlib") copy])
          (let [bytes (t/read-bytes e (k/relative c copy) operation-timeout-ms)
                last-byte (- (count bytes) 2)
                replacement (if (= "00" (subs bytes last-byte)) "01" "00")]
            (k/box e ["patch" copy (str (quot last-byte 2)) replacement])
            (is (not (k/same-bytes? e copy (str oracle "/" direct-a))) row)))))))

(deftest chain [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "cold: status 0; six requests"
          c (k/with-row row (fn [] (start e "chain" "crate-chain" (constantly []))))
          cold (step log "cold"
                 (k/with-row row
                   (fn []
                     (run-build e c "chain" ["crate-chain:a" "crate-chain:b" "crate-chain:c"
                                             "crate-chain:app" "crate-chain:test"] 6 row))))
          result (str (get cold :out) "/crate-chain")
          oracle (str (get c :dir) "/oracle")]
      (check-crates e c log result oracle)
      (step log "test" (check-test e c cold result oracle))
      (step log "offline" (check-offline e c cold))
      (step log "shared" (check-shared e c))
      (step log "control" (check-byte-judge e c result oracle)))))

(deftest conflict [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "conflict"
      (let [diagnostic "error graph crate-chain:c: duplicate linked crate name a from crate-chain:other-a"
            row (str "status 1; " diagnostic "; no request")]
        (k/with-row row
          (fn []
            (let [c (start e "conflict" "crate-chain" (constantly []))
                  ws (get c :ws)
                  manifest (str ws "/foundation/crate-chain/build.sexp")
                  extra (text e c (str ws "/duplicate.sexp"))
                  before (text e c manifest)
                  edited (replace-first (replace-first before ":links [b]}" ":links [b other-b]}")
                                        "(deftarget c\n" (str extra "\n(deftarget c\n"))]
              (k/box e ["write" manifest edited])
              (let [built (build e c "conflict" ["crate-chain:c"])
                    run (get built :run)]
                (exited run 1 row)
                (is (= diagnostic (k/diagnostic run)) row)
                (is (= [] (get built :requests)) row)))))))))

(def peer "_outputs/archive_peer/libarchive_peer.a")
(def native "_outputs/archive_native/libarchive_native.a")
(def archive-args [(str "-Clink-arg=" peer) (str "-Clink-arg=" native)])

(defn- archive-arguments [text]
  (filterv (fn [line] (= "-Clink-arg" (first (split line "=" 2)))) (split-lines text)))

(defn- check-archives [e c log result oracle]
  (step log "archives"
    (let [row "each archive of the build has the bytes of the independent one"]
      (k/with-row row
        (fn []
          (k/box e ["mkdir" (str oracle "/_outputs/archive_peer") (str oracle "/_outputs/archive_native")])
          (k/box e ["copy" (str (get c :ws) "/system/consumer/main.rs") (str oracle "/main.rs")])
          (for [[project mount] [["native" native] ["peer" peer]]]
            (let [crate (str "archive_" project)
                  name (str "lib" crate ".a")]
              (k/box e ["write" (str oracle "/lib.rs")
                        (text e c (str (get c :ws) "/foundation/" project "/lib.rs"))])
              (reproduce e c oracle ["lib.rs"]
                         ["--edition=2024" (str "--crate-name=" crate) "--crate-type=staticlib"
                          target optimize "lib.rs" "-o" (str "../out/" name)] row)
              (k/box e ["copy" (str (get c :scratch) "/action/out/" name) (str oracle "/" mount)])
              (is (k/same-bytes? e (str result "/" project "/archive/" name) (str oracle "/" mount))
                  (str row ": " project)))))))))

(defn- check-renamed [e c linked]
  (let [row "the name of a producer is no part of what consumes it"
        app "consumer:app"
        action "/consumer/app/compile.action"]
    (k/with-row row
      (fn []
        (let [ws (get c :ws)
              original (str ws "/foundation/native")
              renamed (str ws "/foundation/z-native")
              peer-args (assumed-output linked "peer:archive" "libarchive_peer.a")
              native-args (assumed-output linked "native:archive" "libarchive_native.a")
              before (plan e c "before" (into peer-args native-args) app row)
              before-key (k/key-of (get before :run) "action" app "compile")]
          (is (some? before-key) (str row ": the first plan has an action line"))
          (k/box e ["rename" original renamed])
          (substitute e c (str renamed "/build.sexp") ":project \"native\"" ":project \"z-native\"")
          (substitute e c (str ws "/system/consumer/build.sexp") "\"native:archive\"" "\"z-native:archive\"")
          (let [after (plan e c "renamed" (into peer-args (assoc native-args 1 "z-native:archive")) app row)
                after-key (k/key-of (get after :run) "action" app "compile")
                linked-key (k/key-of (get linked :run) "executed" app "compile")]
            (is (and (some? after-key) (= linked-key after-key))
                (str row ": the second plan has the key linked executed"))
            (is (k/same-bytes? e (str (get before :actions) action) (str (get after :actions) action))
                (str row ": both compile.action files have the same bytes"))
            linked-key))))))

(deftest native-link-order [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "linked: status 0; three requests"
          arguments-file (fn [c] (str (get c :dir) "/launcher-arguments"))
          c (k/with-row row
              (fn [] (start e "native-link-order" "native-link-order"
                            (fn [c] [(str "arguments " (arguments-file c))]))))
          app-path "/consumer/app/app"
          linked
          (step log "linked"
            (let [built (k/with-row row
                          (fn [] (run-build e c "linked" ["native:archive" "peer:archive" "consumer:app"] 3 row)))
                  exit-row "OUT/consumer/app/app exits with status 0"
                  args-row "the lines of DIR/launcher-arguments that start with -Clink-arg= are two, PEER then NATIVE"]
              (k/with-row exit-row
                (fn [] (exited (execute e (str (get built :out) app-path)) 0 exit-row)))
              (k/with-row args-row
                (fn [] (is (= archive-args (archive-arguments (text e c (arguments-file c)))) args-row)))
              built))
          app (str (get linked :out) app-path)
          oracle (str (get c :dir) "/oracle")]
      (check-archives e c log (get linked :out) oracle)
      (step log "binary"
        (let [row "the program of the build has the bytes of the independent one"]
          (k/with-row row
            (fn []
              (reproduce e c oracle ["main.rs" peer native]
                         (vec (concat ["--edition=2024" "--crate-name=app" "--crate-type=bin" target optimize]
                                      archive-args ["main.rs" "-o" "../out/app"])) row)
              (is (k/same-bytes? e app (str (get c :scratch) "/action/out/app")) row)))))
      (let [key (step log "renamed" (check-renamed e c linked))]
        (step log "reused"
          (let [row "reused: status 0; no request; consumer:app hit"]
            (k/with-row row
              (fn []
                (let [built (run-build e c "reused" ["consumer:app"] 0 row)]
                  (is (= key (k/key-of (get built :run) "hit" "consumer:app" "compile")) row))))))))))
