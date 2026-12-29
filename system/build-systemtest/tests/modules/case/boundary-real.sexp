(ns build.case.boundary-real
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? includes? replace-first]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["build-engine:boundary" "build-engine:host"])
(def stub-arguments ["work/ocaml/store_stubs.c" "work/src/platform_stubs.c" "work/tests/ownership.c"])
(def cold-build-ms 180000)
; The real Rust replay took 25 s on a loaded host; leave room for its fresh compiler caches.
(def replay-ms 60000)
(def vectors "repo/system/build-engine/tests/vectors")
(def manifest "repo/system/build-engine/tests/fixtures/ocaml-discovery.sexp.in")
(def witness (str k/fixtures "ocaml-discovery/system/ocaml-witness"))
(def compiler-args
  ["-depend" "-modules" "work/a.ml" "work/a.mli" "work/b.ml" "work/c.ml"
   "work/internal/types.ml"])
(def expected-report
  (str "work/a.ml: Types\n"
       "work/a.mli: Types\n"
       "work/b.ml: A Peer\n"
       "work/c.ml: B List Unix\n"
       "work/internal/types.ml:\n"))

(defn- run-in [e c arguments environment timeout]
  (t/run e {:arguments arguments :directory (k/relative c (get c :dir))
            :environment environment :input nil} timeout))

(defn- host [e c out]
  (run-in e c [(str out "/build-engine/host/test") "--repository" (get c :ws)]
          {} replay-ms))

(defn- report [e w destination]
  (let [run (run-in e w
                    (into [(str (k/pinned-root e) "/ocaml/run.sh")] compiler-args)
                    {"PATH" (k/host-path e) "LC_ALL" "C"} operation-timeout-ms)
        row "reports: two reports of the compiler itself"]
    (is (= 0 (get run :exit)) (str row ": -depend -modules: " (get run :stderr)))
    (is (= expected-report (get run :stdout)) (str row ": " destination " has the five records"))
    (k/box e ["write" destination (get run :stdout)])))

(defn- reports [e w]
  (let [dir (get w :dir)
        work (str dir "/work")
        source (str work "/a.ml")
        original (str dir "/ocaml-report")
        edited (str dir "/edited-ocaml-report")]
    (k/box e ["mkdir" dir])
    (k/box e ["copy" witness work])
    (report e w original)
    (let [before (t/read-file e (k/relative w source) operation-timeout-ms)
          after (replace-first before "let x = 1\n" "let x = 17\n")]
      (is (not= before after) "reports: two reports of the compiler itself: the body edit applies")
      (k/box e ["write" source after]))
    (report e w edited)
    [original edited]))

(defn- replay-work [e name]
  (let [dir (str (k/root e) "/" name)]
    {:dir dir :ws (str dir "/workspace") :config (str dir "/config")
     :toolchain (str dir "/toolchain") :store (str dir "/store")}))

(defn- boundary [e w out reports]
  (let [root (k/root e)]
    (k/vector-workspace e w)
    (k/create-store e w)
    (run-in e w
            (into [(str out "/build-engine/boundary/test") (get w :dir)
                   (str (k/pinned-root e) "/rust/run.sh") (k/host-path e)
                   (str root "/" vectors "/expected.tsv") (str root "/" manifest)]
                  reports)
            {} replay-ms)))

(deftest boundary-real [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [[c out]
          (step log "built"
            (let [[c {:keys [run out]}]
                  (k/with-row "built: status 0"
                    (fn []
                      (let [c (k/pinned-toolchains e (k/start-case e "boundary-build") ["rust" "ocaml"])]
                        ; OCaml's launcher delegates these three actions directly to zig cc.
                        (k/observe-arguments e c stub-arguments)
                        (k/create-store e c)
                        [c (k/build e c "built" [] labels cold-build-ms)])))]
              (is (= 0 (get run :exit)) (str "built: status 0: " (get run :stderr)))
              [c out]))]
      (step log "host-repository"
        (let [run (k/with-row "host-repository: status 0" (fn [] (host e c out)))]
          (is (= 0 (get run :exit))
              (str "host-repository: status 0: the snapshots that the engine's test holds are those "
                   "of the workspace as it is: "
                   (get run :stderr) (get run :stdout)))))
      (let [[w files]
            (step log "reports"
              (k/with-row "reports: two reports of the compiler itself"
                (fn []
                  (let [w (replay-work e "real")]
                    [w (reports e w)]))))]
        (step log "boundary"
          (let [run (k/with-row "boundary: status 0" (fn [] (boundary e w out files)))]
            (is (= 0 (get run :exit))
                (str "boundary: status 0: the engine's boundary test passes with the real compilers "
                     "behind its backends: "
                     (get run :stderr) (get run :stdout)))))
        (step log "control"
          (k/with-row "control: a changed snapshot and a truncated compiler report are refused"
            (fn []
              (let [snapshot (str (get c :ws) "/system/build-engine/tests/repository-inputs"
                                  "/foundation/sexp-lang/modules/string.sexp")
                    bad (replay-work e "bad-report")
                    short-report (str (get bad :dir) "/short-report")
                    text (t/read-file e (k/relative w (second files)) operation-timeout-ms)]
                (k/box e ["mkdir" (get bad :dir)])
                (k/box e ["write" short-report
                          (replace-first text "work/internal/types.ml:\n" "")])
                (let [run (boundary e bad out [(first files) short-report])]
                  (is (and (some? (get run :exit)) (not= 0 (get run :exit))
                           (includes? (get run :stderr) "malformed OCaml report: missing record for internal/types.ml"))
                      (str "control: a truncated compiler report is refused: " (get run :stderr))))
                (k/box e ["append" snapshot "\n; A changed snapshot.\n" "1"])
                (let [run (host e c out) said (get run :stdout)]
                  (is (and (= 1 (get run :exit)) (includes? said "FAIL inputs: external run-source snapshots match the live repository")
                           (includes? said "string.sexp") (ends-with? said " checks, 1 failures\n"))
                      (str "control: a changed snapshot is refused: " said)))))))))))
