(ns build.case.live-mmap
  (:require [build.cases :as cases :refer [appears-ms box build build-command build-timeout-ms
                                 create-store diagnostic engine error-code files-below held-to
                                 inspector key-of launch-count listing program program-build-ms
                                 relative reproduce start-case together waiting-toolchain
                                 with-row write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? replace split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["p:app"])

(defn- build-file [output module?]
  (str "(ns build {:project \"p\" :product \"p\"}\n"
       "  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-binary]]"
       (if module? " [p.options :as options]" "") "))\n"
       "(deftarget app\n"
       "  (rust-binary {:edition \"2024\" :optimize \"0\" :crate \"l_app\" :flags []\n"
       "                :features [] :cfgs [] :root \"main.rs\" :srcs [\"main.rs\"] :links []\n"
       "                :output " output "}))\n"))

(defn- prepare [e name output module?]
  (let [c (start-case e name)
        p (str (get c :ws) "/foundation/p")]
    (box e ["mkdir" p])
    (box e ["write" (str p "/main.rs") "fn main() { println!(\"O\"); }\n"])
    (box e ["write" (str p "/build.sexp") (build-file output module?)])
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (waiting-toolchain e c)
    (create-store e c)
    (assoc c :config (get c :waiting-config))))

(defn- add-driver [e c]
  (let [toolchain (get c :waiting-toolchain)
        link-plan (str toolchain "/link.plan")
        driver (str toolchain "/driver")
        driver-plan (str driver ".plan")
        pinned (t/read-file e (relative c link-plan) operation-timeout-ms)
        marker-prefix (str "append " (get c :dir) "/driver-ran ")
        marker-line (str marker-prefix "O")
        text (str marker-line "\n" pinned)
        marks (filterv (fn [line] (starts-with? line marker-prefix)) (split-lines text))]
    (is (= [marker-line] marks) "driver: the plan holds one O as the driver-ran append text")
    (box e ["copy" (str toolchain "/link") driver])
    (box e ["write" driver-plan text])
    (box e ["write" link-plan (str "exec " driver "\n")])
    (box e ["write" (str (get c :ws) "/toolchains.sexp")
            (replace cases/catalog "(file \"link.plan\")"
                     "(file \"link.plan\") (file \"driver\") (file \"driver.plan\")")])
    {:path driver-plan :marker-prefix marker-prefix}))

(defn- compile-writer [e c]
  (let [writer (str (get c :dir) "/mmap-write")
        run (reproduce e c :pinned "repo/system/build-cli/tests/acceptance" ["mmap-write.rs"]
                       ["--edition=2024" "--target=x86_64-unknown-linux-gnu"
                        "mmap-write.rs" "-o" writer])]
    (is (= 0 (get run :exit)) (str "mmap-write compiles with the pinned compiler: " (get run :stderr)))
    writer))

(defn- plan-key [e c tag options]
  (let [run (engine e c
                    (into (into ["plan" "--config" (get c :config) "--workspace" (get c :ws)
                                 "--scratch" (get c :scratch)
                                 "--emit-actions" (str (get c :dir) "/" tag ".actions")]
                                options)
                          labels)
                    operation-timeout-ms)
        command (if (empty? options) "plan p:app" "plan --declarations")]
    (is (= 0 (get run :exit)) (str tag ": " command " exited with status 0: " (get run :stderr)))
    (let [key (key-of run "action" "p:app" "compile")
          planned (filterv (fn [line] (starts-with? line "action p:app "))
                           (split-lines (get run :stdout)))]
      (is (and (= 1 (count planned)) (some? key) (not= "" key))
          (str tag ": " command " gave one key for the action of p:app before the edit: "
               (get run :stdout)))
      key)))

(defn- mmap-build [e c writer edit options]
  (let [dir (get c :dir)
        name (str dir "/writer")
        build-name (str dir "/b1")
        mapped (str dir "/mapped")
        done (str dir "/done")
        writer-row "the writer exited with status 0"
        marker-prefix (get edit :marker-prefix)
        start-writer ["start" name "--" writer (get edit :path) mapped
                      (str dir "/ready") (str dir "/release") done]
        before (launch-count e c)]
    (together e [(if (some? marker-prefix) (conj start-writer marker-prefix) start-writer)
                 ["await-file" mapped appears-ms]
                 (into ["run" build-name program-build-ms "--"]
                       (build-command c (get c :config) "b1" options labels))
                 ["write" done ""]
                 ["wait" name appears-ms]]
              (+ appears-ms program-build-ms appears-ms operation-timeout-ms)
              [["await-file" mapped writer-row] ["wait" name writer-row]
               ["wait" build-name "the build: one request"]])
    (let [run (with-row writer-row #(program e name))]
      (is (= 0 (get run :exit))
          (str writer-row "; the mapping was open during the build: "
               (get run :stderr))))
    (held-to e c "b1" before)))

(defn- rejected [e c b key]
  (let [run (get b :run)
        out (get b :out)]
    (is (= 1 (get run :exit)) (str "edited: build status 1: " (get run :stderr)))
    (is (= [key] (get b :requests)) "edited: one request under the key planned")
    (is (= key (key-of run "rejected" "p:app" "compile"))
        (str "edited: p:app rejected under the key planned: " (get run :stdout)))
    (is (contains? #{[[out "absent"]] [[out "directory"]]} (listing e [out]))
        "edited: nothing under its output")
    (is (= [] (files-below e (str (get c :index) "/entries")))
        "edited: no entry in the index")))

(defn- provisional [e c binary]
  (let [path (str (get c :scratch) "/action/out/" binary)
        row "it prints O: the attempt was of the bytes read first"
        run (with-row row #(t/run e (assoc t/plain-fields :arguments [path]) operation-timeout-ms))]
    (is (= [0 "O\n"] [(get run :exit) (get run :stdout)])
        row)))

(defn- named-change [b watched]
  (is (= (str "error inputs-changed " watched " changed after it was read")
         (diagnostic (get b :run)))
      (str "named: error inputs-changed " watched " changed after it was read: "
           (get (get b :run) :stderr))))

(defn- stable-build [e c original watched options key binary]
  (box e ["replace" original watched])
  (let [b (build e c "stable" options labels build-timeout-ms)
        run (get b :run)
        output (str (get b :out) "/p/app/" binary)
        [[_ kind]] (listing e [output])]
    (is (= 0 (get run :exit)) (str "stable: status 0: " (get run :stderr)))
    (is (= key (key-of run "executed" "p:app" "compile"))
        (str "stable: executed p:app compile " key ", the key planned"))
    (is (starts-with? kind "file executable ")
        (str "stable: its output is there, executable: p/app/" binary ": " kind))))

(defn- check-file-edit [e log c edit binary driver-mark]
  (let [watched (get edit :path)
        writer (step log "compile-writer" (compile-writer e c))
        key (step log "planned" (plan-key e c "planned" []))
        original (str (get c :dir) "/original")
        b (step log "edited"
            (box e ["copy" watched original])
            (let [b (mmap-build e c writer edit [])]
              (rejected e c b key)
              b))]
    (step log "provisional" (provisional e c binary))
    (if (some? driver-mark)
      (step log "seen"
        (is (= "inputs-changed" (error-code (get b :run)))
            (str "seen: inputs-changed: " (get (get b :run) :stderr)))
        (is (= (str driver-mark "\n")
               (t/read-file e (relative c (str (get c :dir) "/driver-ran")) operation-timeout-ms))
            (str "seen: driver-ran is the line " driver-mark
                 "; the action ran with the file as it had become")))
      (do
        (step log "named" (named-change b watched))
        (step log "stable" (stable-build e c original watched [] key binary))))))

(deftest driver [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "driver" "\"app\"" false)
          edit (add-driver e c)]
      (check-file-edit e log c edit "app" "N"))))

(deftest source [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "source" "\"app\"" false)]
      (add-driver e c)
      (check-file-edit e log c {:path (str (get c :ws) "/foundation/p/main.rs")} "app" "O"))))

(deftest module [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "module" "options/output" true)
          modules (str (get c :ws) "/foundation/p/modules")
          watched (str modules "/options.sexp")]
      (box e ["mkdir" modules])
      (box e ["write" watched "(ns p.options)\n(def output \"O\")\n"])
      (check-file-edit e log c {:path watched} "O" nil))))

(deftest manifest [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "manifest" "\"O\"" false)]
      (check-file-edit e log c {:path (str (get c :ws) "/foundation/p/build.sexp")} "O" nil))))

(deftest catalog [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "catalog" "\"app\"" false)
          watched (str (get c :ws) "/toolchains.sexp")]
      (box e ["append" watched "; O\n" "1"])
      (check-file-edit e log c {:path watched} "app" nil))))

(defn- evaluate-bundle [e c path]
  (let [run (engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws)
                        "--emit" path]
                    operation-timeout-ms)]
    (is (= 0 (get run :exit)) (str path ": evaluate exited with status 0: " (get run :stderr)))
    (let [[[_ kind]] (listing e [path])]
      (is (and (starts-with? kind "file ") (not (ends-with? kind " 0")))
          (str path ": evaluate left its bundle, not empty")))))

(defn- replace-bundle [e c replacement active options]
  (let [dir (get c :dir)
        name (str dir "/changed")
        ready (str dir "/ready")
        before (launch-count e c)]
    (together e [(into ["start" name "--"]
                       (build-command c (get c :config) "changed" options labels))
                 ["await-file" ready appears-ms]
                 ["replace" replacement active]
                 ["write" (str dir "/release") ""]
                 ["wait" name program-build-ms]]
              (+ appears-ms program-build-ms operation-timeout-ms)
              [["await-file" ready "inputs-changed"] ["wait" name "inputs-changed"]])
    (held-to e c "changed" before)))

(defn- check-bundle-edit [e log c mmap?]
  (let [dir (get c :dir)
        original (str dir "/original.bundle")
        alternate (str dir "/alternate.bundle")
        active (str dir "/active.bundle")
        replacement (str dir "/replacement")
        options ["--declarations" active]
        key (step log "planned"
              (evaluate-bundle e c original)
              (box e ["write" (str (get c :ws) "/foundation/p/build.sexp") (build-file "\"N\"" false)])
              (evaluate-bundle e c alternate)
              (let [old (plan-key e c "original-plan" ["--declarations" original])
                    new (plan-key e c "alternate-plan" ["--declarations" alternate])]
                (is (not= old new)
                    "planned: the two keys differ; a plan follows the bundle that it is given")
                old))]
    (step log "edited"
      (box e ["copy" original active])
      (let [b (if mmap?
                (mmap-build e c (compile-writer e c) {:path active} options)
                (do
                  (box e ["copy" alternate replacement])
                  (replace-bundle e c replacement active options)))]
        (if mmap?
          (named-change b active)
          (is (= "inputs-changed" (error-code (get b :run)))
              (str "bundle-replace: inputs-changed: " (get (get b :run) :stderr))))
        (is (= "same\n" (get (inspector e ["same" alternate active]) :stdout))
            "edited: ACTIVE has the bytes of alternate.bundle")
        (rejected e c b key)))
    (step log "stable" (stable-build e c original active options key "O"))))

(deftest bundle-replace [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (check-bundle-edit e log (prepare e "bundle-replace" "\"O\"" false) false)))

(deftest bundle-mmap [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (check-bundle-edit e log (prepare e "bundle-mmap" "\"O\"" false) true)))
