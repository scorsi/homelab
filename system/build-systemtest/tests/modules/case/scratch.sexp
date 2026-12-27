(ns build.case.scratch
  (:require [build.cases :refer [add-fixture appears-ms box build build-command build-timeout-ms
                                  create-store diagnostic engine inspector key-of
                                  launch-count launcher-plan listing object-path outputs present?
                                  program program-build-ms relative reproduce stand-in-toolchain
                                  start-case together waiting-toolchain with-row write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [includes? split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def gen-library "/chain/gen/libchain_gen.a")
(def other-library "/chain/other/libchain_other.a")
(def action-library "/action/out/libchain_other.a")

(defn- prepare [e name]
  (let [c (start-case e name)]
    (add-fixture e c "producer")
    (stand-in-toolchain e c [])
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (create-store e c)
    c))

(defn- read-text [e c path]
  (t/read-file e (relative c path) operation-timeout-ms))

(defn- same? [e first-file second-file]
  (= "same\n" (get (inspector e ["same" first-file second-file]) :stdout)))

(defn- nonempty-file? [kind]
  (and (starts-with? kind "file ") (pos? (parse-number (last (split kind " "))))))

(defn- build-arguments [c tag options labels]
  (vec (rest (build-command c (get c :config) tag options labels))))

(defn- refusal [e c tag options]
  (let [run (engine e c (build-arguments c tag options ["chain:other"]) build-timeout-ms)]
    (is (= 2 (get run :exit)) (str tag ": status 2; stderr: " (get run :stderr)))
    run))

(defn- empty-trace? [e c tag path]
  (let [trace (or path (str (get c :traces) "/" tag ".trace"))]
    (or (not (present? e trace)) (= "" (read-text e c trace)))))

(deftest overlap [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "scratch-overlap")
          dir (get c :dir)
          arena (str dir "/arena")
          a (str arena "/action")
          alias (str dir "/alias")
          trace (str a "/trace")
          expected (str dir "/expected")
          sentinel (str a "/sentinel")
          sentinels [sentinel (str a "/action/sentinel") (str a "/inside/action/sentinel")]]
      (together e [["mkdir" (str a "/inside/action") (str a "/action")]
                   ["write" expected "sentinel\n"]
                   ["copy" expected sentinel]
                   ["copy" expected (str a "/action/sentinel")]
                   ["copy" expected (str a "/inside/action/sentinel")]
                   ["link" arena alias]] operation-timeout-ms)
      (step log "overlapping-options"
        (for [option ["workspace" "store" "index" "out" "trace"]
              [relation scratch] [["equal" a] ["parent" arena]
                                  ["inside" (str a "/inside")]
                                  ["alias" (str alias "/action/inside")]]]
          (let [tag (str option "-" relation)
                flag (str "--" option)
                protected (if (= option "trace") trace a)
                run (refusal e c tag ["--scratch" scratch flag protected])
                line (diagnostic run)]
            (is (and (starts-with? line "error usage --scratch ")
                     (includes? line (str " overlaps " flag " ")))
                (str tag ": a line of standard error starts with error usage --scratch "
                     "and holds overlaps " flag ": " line))
            (is (empty-trace? e c tag (when (= option "trace") trace)) (str tag ": no request"))
            (is (same? e expected sentinel) (str tag ": A/sentinel has its bytes"))
            (when (not= scratch arena)
              (is (same? e expected (str scratch "/action/sentinel"))
                  (str tag ": SCRATCH/action/sentinel has its bytes"))))))
      (step log "prospective"
        (let [run (refusal e c "prospective"
                           ["--scratch" arena "--out" (str alias "/action/new-out")])]
          (is (= (str "error usage --scratch " arena " overlaps --out " a "/new-out\n")
                 (get run :stderr))
              "prospective: a path that does not exist yet is resolved through the link that leads to it")
          (is (empty-trace? e c "prospective" nil) "prospective: no request")
          (for [file sentinels]
            (is (same? e expected file) (str "prospective: the three sentinels have their bytes: " file)))
          (is (= [[(str a "/new-out") "absent"]] (listing e [(str a "/new-out")]))
              "prospective: A/new-out is not there")))
      (step log "trace-file"
        (box e ["copy" expected trace])
        (let [run (refusal e c "trace-file" ["--scratch" trace "--trace" trace])]
          (is (= (str "error usage --scratch " trace " overlaps --trace " trace "\n")
                 (get run :stderr))
              "trace-file: error usage --scratch A/trace overlaps --trace A/trace")
          (is (same? e expected trace) "trace-file: the file has its bytes"))))))

(deftest recheck [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "scratch-recheck")
          out (str (get c :dir) "/retargeted.out")
          before (launch-count e c)]
      (launcher-plan e c (get c :toolchain) []
                     [(str "link " (get c :scratch) "/action/out " out) "exit 0"])
      (step log "retargeted"
        (let [run (engine e c (build-arguments c "retargeted" ["--out" out]
                                               ["chain:gen" "chain:other"]) build-timeout-ms)
              line (diagnostic run)
              library (str out "/libchain_gen.a")]
          (is (some? (key-of run "executed" "chain:gen" "compile")) "retargeted: chain:gen executed")
          (is (some? (key-of run "failed" "chain:other" "compile")) "retargeted: chain:other failed")
          (is (and (starts-with? line "error execution chain:other: --scratch ")
                   (includes? line " overlaps --out "))
              (str "retargeted: the paths are checked again before each action: " line))
          (is (= (inc before) (launch-count e c)) "retargeted: one launch")
          (is (nonempty-file? (second (first (listing e [library]))))
              "retargeted: libchain_gen.a is not empty: the first action's directory was not removed"))))))

(defn- input-object [e c]
  (let [path (str (get c :ws) "/foundation/chain/main.rs")
        kind (second (first (listing e [path])))
        hashed (t/succeeded
                 (t/run e (assoc t/plain-fields
                                 :arguments ["store-tool/cas-test-tool" "hash-blob"]
                                 :input (read-text e c path))
                        operation-timeout-ms))
        id (first (split-lines (get hashed :stdout)))]
    (is (starts-with? kind "file plain ") "main.rs is a regular non-executable input")
    (object-path c (str "blob," (last (split kind " ")) "," id))))

(deftest concurrent [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "scratch-concurrent")
          dir (get c :dir)
          scratch (get c :scratch)
          warm (step log "warm"
                 (let [b (build e c "warm" [] ["chain:gen"] build-timeout-ms)
                       run (get b :run)]
                   (is (= 0 (get run :exit)) "the build before the two passed: warm exited with status 0")
                   (is (some? (key-of run "executed" "chain:gen" "compile"))
                       "the build before the two passed: warm executed chain:gen")
                   b))
          shared (str (get c :traces) "/shared.trace")
          input (input-object e c)
          before (launch-count e c)
          launch-snapshot (str dir "/launches.then")
          shared-snapshot (str dir "/shared.then")
          held (str scratch "/action/work/held")
          held-snapshot (str dir "/held.then")
          owner (str dir "/owner")
          contender (str dir "/contender")
          hit (str dir "/hit")
          hit-trace (str (get c :traces) "/hit.trace")
          ready (str dir "/ready")
          input-row "a contender publishes its input and then waits for the scratch"
          hit-row "a build that only hits does not wait"
          ends-row "the two builds end well, one after the other"
          config (get c :config)]
      (waiting-toolchain e c)
      (step log "hold-and-release"
        (let [observe
              (together e
                        [(into ["start" owner "--"]
                               (build-command c (get c :waiting-config) "owner"
                                              ["--index" (str dir "/owner.index") "--trace" shared]
                                              ["chain:other"]))
                         ["await-file" ready appears-ms]
                         ["list" input]
                         ["copy" held held-snapshot]
                         ["link" dir (str dir "/alias")]
                         (into ["start" contender "--"]
                               (build-command c config "contender"
                                              ["--scratch" (str dir "/alias/scratch") "--trace" shared]
                                              ["chain:app"]))
                         ["await-file" input appears-ms]
                         (into ["run" hit appears-ms "--"]
                               (build-command c config "hit" ["--trace" hit-trace] ["chain:gen"]))
                         ["alive" (str contender ".pid")]
                         ["list" held]
                         ["copy" shared shared-snapshot]
                         ["copy" (get c :launches) launch-snapshot]
                         ["write" (str dir "/release") ""]
                         ["wait" owner program-build-ms]
                         ["wait" contender program-build-ms]]
                        (+ (* 3 appears-ms) (* 2 program-build-ms) operation-timeout-ms)
                        [["await-file" ready "the first compiler runs in the reserved directory"]
                         ["await-file" input input-row] ["wait" hit hit-row]
                         ["wait" owner ends-row] ["wait" contender ends-row]])
              owner-run (with-row ends-row #(program e owner))
              contender-run (with-row ends-row #(program e contender))
              hit-run (with-row hit-row #(program e hit))
              [input-before contender-state held-while-waiting] (split-lines (get observe :stdout))
              k1 (key-of owner-run "executed" "chain:other" "compile")
              k2 (key-of contender-run "executed" "chain:app" "compile")]
          (is (= (str scratch "/action/work\n") (read-text e c held-snapshot))
              "the first compiler runs in the reserved directory")
          (is (and (= "alive" contender-state)
                   (starts-with? held-while-waiting (str held " "))
                   (nonempty-file? (subs held-while-waiting (inc (count held)))))
              "the tree of the first action is whole while the contender waits")
          (is (and (= (str input " absent") input-before) (= "alive" contender-state)
                   (present? e input))
              (str input-row ", also when it names it through a link"))
          (is (and (= 0 (get hit-run :exit))
                   (some? (key-of hit-run "hit" "chain:gen" "compile"))
                   (empty-trace? e c "hit" hit-trace))
              (str hit-row ": status 0 within its bound; chain:gen hit; no request"))
          (is (same? e (str (outputs c "hit") gen-library) (str (get warm :out) gen-library))
              "a build that only hits does not wait: its library has the bytes of warm's")
          (is (and (= (str "request " k1 " staticlib\n") (read-text e c shared-snapshot))
                   (= (+ before 2) (count (split (read-text e c launch-snapshot) "\n" -1))))
              "nothing else ran while the first action held the scratch")
          (is (and (= [0 0] [(get owner-run :exit) (get contender-run :exit)]) k1 k2
                   (= (str "request " k1 " staticlib\nresult " k1 " ok\n"
                           "request " k2 " bin\nresult " k2 " ok\n")
                      (read-text e c shared))
                   (= (+ before 2) (launch-count e c)))
              (str ends-row ": owner: " (get owner-run :stderr)
                   "; contender: " (get contender-run :stderr)))
          (is (not (present? e (str dir "/host-tool-ran"))) "no compiler of the host ran")))
      (step log "outputs"
        (let [app (with-row "the outputs are whole"
                    #(t/run e (assoc t/plain-fields :arguments [(str (outputs c "contender") "/chain/app/app")])
                            operation-timeout-ms))
              independent (reproduce e (assoc c :toolchain (get c :waiting-toolchain)) :uncounted
                                     (str (get c :ws) "/foundation/chain") ["other.rs"]
                                     ["--edition=2024" "--crate-name=chain_other"
                                      "--crate-type=staticlib" "--target=x86_64-unknown-linux-gnu"
                                      "-Copt-level=2" "other.rs" "-o" "../out/libchain_other.a"])]
          (is (= 0 (get app :exit)) "the outputs are whole: contender.out/chain/app/app exits with status 0")
          (is (= 0 (get independent :exit))
              (str "the outputs are whole: the independent compilation succeeds: " (get independent :stderr)))
          (is (same? e (str (outputs c "owner") other-library) (str scratch action-library))
              "the outputs are whole: the owner's library has the bytes of an independent compilation"))))))

(deftest recovery [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "scratch-recovery")
          dir (get c :dir)
          scratch (get c :scratch)
          store (get c :store)
          sentinel (str store "/sentinel")
          held (str scratch "/action/work/held")
          link (str scratch "/action/work/link")
          killed (str dir "/killed")
          recovered (str dir "/recovered")
          killed-trace (str (get c :traces) "/killed.trace")
          recovered-trace (str (get c :traces) "/recovered.trace")
          ready (str dir "/ready")
          killed-row "the engine was killed inside its action"
          recovered-row "the next build takes the scratch without waiting for the old compiler"
          snapshot (str dir "/killed.then")
          library (str scratch action-library)
          recovered-library (str (outputs c "recovered") other-library)]
      (waiting-toolchain e c)
      (step log "kill-and-recover"
        (let [observed
              (together e
                        [(into ["start" killed "--"]
                               (build-command c (get c :waiting-config) "killed"
                                              ["--trace" killed-trace] ["chain:other"]))
                         ["await-file" ready appears-ms]
                         ["write" sentinel "protected\n"]
                         ["link" store link]
                         ["signal" killed "SIGKILL"]
                         ["wait" killed appears-ms]
                         ["copy" killed-trace snapshot]
                         ["list" held]
                         ["write" (str dir "/cancel") ""]
                         (into ["run" recovered operation-timeout-ms "--"]
                               (build-command c (get c :config) "recovered"
                                              ["--trace" recovered-trace] ["chain:other"]))
                         ["alive" (str dir "/launcher.pid")]
                         ; The process backend collects the orphaned launcher when this command ends.
                         ["write" (str dir "/release") ""]]
                        (+ (* 2 appears-ms) (* 2 operation-timeout-ms))
                        [["await-file" ready killed-row] ["wait" killed killed-row]
                         ["wait" recovered recovered-row] ["alive" (str dir "/launcher.pid") recovered-row]])
              killed-run (with-row killed-row #(program e killed))
              recovered-run (with-row recovered-row #(program e recovered))
              [held-line alive] (split-lines (get observed :stdout))
              trace (split (read-text e c snapshot) "\n" -1)]
          (is (and (= "SIGKILL" (get killed-run :signal))
                   (= 2 (count trace)) (= "" (last trace))
                   (starts-with? (first trace) "request ")
                   (starts-with? held-line (str held " "))
                   (nonempty-file? (subs held-line (inc (count held)))))
              killed-row)
          (is (and (= 0 (get recovered-run :exit)) (= "alive" alive))
              (str recovered-row ": " (get recovered-run :stderr)))
          (is (= 1 (count (filter (fn [line] (starts-with? line "request "))
                                  (split-lines (read-text e c recovered-trace)))))
              "it replaces the stale tree and follows no link of it: one request in its trace")
          (is (= [[held "absent"] [link "absent"]] (listing e [held link]))
              "it replaces the stale tree and follows no link of it: work/held and work/link are absent")
          (is (= "protected\n" (read-text e c sentinel))
              "it replaces the stale tree and follows no link of it: store/sentinel has its bytes")
          (is (same? e recovered-library library)
              "it replaces the stale tree and follows no link of it: its library has the bytes of scratch/action/out/libchain_other.a")))
      (step log "recovered-hit"
        (let [b (build e c "recovered-hit" [] ["chain:other"] build-timeout-ms)
              run (get b :run)]
          (is (and (= 0 (get run :exit)) (empty? (get b :requests))
                   (some? (key-of run "hit" "chain:other" "compile"))
                   (nonempty-file? (second (first (listing e [library])))))
              "a hit leaves the scratch alone: status 0; no request; scratch/action/out/libchain_other.a is still there")
          (is (same? e recovered-library (str (get b :out) other-library))
              "a hit leaves the scratch alone: the same library"))))))

(deftest symlink [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "scratch-symlink")
          store (get c :store)
          sentinel (str store "/sentinel")
          action (str (get c :scratch) "/action")
          before (launch-count e c)]
      (together e [["write" sentinel "protected\n"] ["link" store action]] operation-timeout-ms)
      (step log "planted"
        (let [run (engine e c (build-arguments c "planted" [] ["chain:other"]) build-timeout-ms)
              key (key-of run "failed" "chain:other" "compile")
              trace (str (get c :traces) "/planted.trace")
              out (outputs c "planted")
              listed (listing e [out])]
          (is (= 1 (get run :exit)) "planted: status 1")
          (is (= (str "error execution chain:other: " action
                      " must be a real directory owned by the build user\n")
                 (get run :stderr))
              "planted: DIR/scratch/action must be a real directory owned by the build user")
          (is (and key (= (str "request " key " staticlib\nresult " key " error execution\n")
                          (read-text e c trace)))
              "planted: one request, whose result line ends with error execution")
          (is (= before (launch-count e c)) "planted: no launch")
          (is (or (= [[out "absent"]] listed) (= [[out "directory"]] listed))
              "planted: nothing under its output, an empty directory included")
          (is (= [[action (str "link " store)]] (listing e [action])) "planted: the link is still a link")
          (is (= "protected\n" (read-text e c sentinel)) "planted: the sentinel has its bytes"))))))
