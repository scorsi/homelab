(ns bootstrap.gate-order
  "bootstrap/gate.sh with stand-ins: what system/test-cli/docs/gate.md says it starts.

  ON DEMAND: this scenario is in bootstrap/on-demand.labels, so the gate does not check
  its own order; this scenario does, when asked. It needs a build configuration whose
  PATH has git and ln besides the bootstrap's prerequisites, which the gate's has not.

  A checkout is made of the gate alone, committed by the host's git, with a stand-in as
  bootstrap/tools/build.sh. The programs that the gate expects to have been restored
  (E0, E1, the ownership program, checks, the test command) are stand-ins put under WORK
  before the gate starts. Each records its name and its arguments in one log."
  (:require [bootstrap.cases :as cases :refer [box command-timeout-ms host-program stand-in
                                              start-case]]
            [sexp-lang.string :refer [ends-with? includes? join split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(def ^:private compilers ["zig" "rustc" "ocamlopt" "cc" "gcc"])
(def ^:private only-looked-for ["unshare" "newuidmap" "newgidmap" "flock"])
(def ^:private distribution ["box-real" "ld-linux-x86-64.so.2" "libc.so.6" "libm.so.6"])
(def ^:private run-name "bootstrap/run.aaaaaaaa")

(defn- as-set [coll]
  (into #{} coll))

(defmacro each!
  "Evaluates BODY with NAME bound to each item of COLL, in order."
  [[name coll] & body]
  `(reduce (fn [_# ~name] ~@body nil) nil ~coll))

(def ^:private suites
  ["acceptance" "supervision" "passes" "small" "runner" "isolation" "vectors" "formats"
   "tracer" "labels"])

(def ^:private gate-labels ["alpha:first" "beta:second"])
(def ^:private hidden-labels ["gamma:third"])

(def ^:private order
  (into ["build.sh" "E0 store-create" "E0 sexp-lang" "E0 content-addressed-store"
         "ownership" "E0 build" "E1 package" "E1 test"]
        (concat (map (fn [suite] (str "checks " suite)) suites)
                ["test-command alpha:first" "test-command gamma:third"])))

(defn- text [e c path]
  (t/read-file e (subs path (inc (count (get c :root)))) command-timeout-ms))

(defn- listed [e path]
  (get (box e ["list" path]) :stdout))

(defn- absent? [e path]
  (= (str path " absent\n") (listed e path)))

;; ---- the host's programs -------------------------------------------------------------

(defn- needed [e c]
  (let [row "prerequisites: git and ln are on the PATH of the build configuration"]
    (mapv (fn [name]
            (try
              (host-program e c name)
              (catch :test/failure _
                (is false (str row "; " name " is not (ask with such a configuration)")))))
          ["git" "ln"])))

(defn- gate-path
  "ROOT/path, the PATH that the gate is given: links to the host's programs, and
  stand-ins that record a start for the compilers and for what the gate only looks for."
  [e c]
  (let [links (into cases/prerequisites ["git" "ln"])
        ran (str (get c :root) "/rec/host-ran")]
    (each! [name (into compilers only-looked-for)]
      (stand-in e c name [(str "count " ran) "exit 99"]))
    (let [path (str (get c :root) "/path")]
      (each! [name links]
        (box e ["link" (host-program e c name) (str path "/" name)]))
      path)))

;; ---- stand-ins -----------------------------------------------------------------------

(defn- place
  "Makes DIRECTORY/NAME a stand-in with the plan LINES."
  [e c directory name lines]
  (let [launcher (str directory "/" name)
        source (str (get c :root) "/box")]
    (box e (into ["mkdir" directory ";" "copy" (str source "/box") launcher ";"]
                 (concat (mapcat (fn [file]
                                   ["link" (str source "/" file) (str directory "/" file) ";"])
                                 distribution)
                         ["write" (str launcher ".plan") (str (join "\n" lines) "\n")])))))

(defn- recording [c tag]
  (let [log (str (get c :root) "/rec/log")]
    [(str "append " log " @" tag) (str "arguments " log) (str "say wrote " tag)]))

(defn- failing [argument]
  [(str "when-argument " argument) "exit 1" "end"])

(defn- environment-lines
  "The lines that end a stand-in by copying its environment to PATH; VERBS follow, each
  a vector of the verb and its first arguments."
  [c path verbs]
  (concat ["argument copy" "argument /proc/self/environ" (str "argument " path)]
          (mapcat (fn [verb]
                    (into ["argument ;"] (map (fn [word] (str "argument " word)) verb)))
                  verbs)
          [(str "exec " (get c :root) "/box/box")]))

;; ---- the checkout --------------------------------------------------------------------

(defn- git [e c program arguments]
  (t/succeeded
    (t/run e
           {:arguments (into [program "-C" (str (get c :root) "/checkout")] arguments)
            :directory "."
            :environment {"PATH" (str (get c :root) "/path")
                          "GIT_CONFIG_NOSYSTEM" "1"
                          "GIT_CONFIG_GLOBAL" "/dev/null"
                          "GIT_AUTHOR_NAME" "t" "GIT_AUTHOR_EMAIL" "t@example.invalid"
                          "GIT_COMMITTER_NAME" "t" "GIT_COMMITTER_EMAIL" "t@example.invalid"}
            :input nil}
           command-timeout-ms)))

(defn- start-gate
  "Returns the case: the gate's PATH, a committed checkout and its revision."
  [e]
  (let [c (start-case e)
        [git-program _] (needed e c)
        home (get c :root)
        checkout (str home "/checkout")
        tools (str checkout "/bootstrap/tools")
        record (str home "/rec")]
    (box e ["mkdir" record ";" "mkdir" tools ";"
            "copy" (str (get c :bootstrap) "/gate.sh") (str checkout "/bootstrap/gate.sh") ";"
            "write" (str checkout "/bootstrap/gate.labels") (str (join "\n" gate-labels) "\n") ";"
            "write" (str checkout "/bootstrap/hidden.labels") (str (join "\n" hidden-labels) "\n") ";"
            "write" (str checkout "/.gitignore") "ignored\n" ";"
            "write" (str checkout "/ignored") "not of HEAD\n"])
    (let [path (gate-path e c)]
      (place e c tools "build.sh"
             (concat (recording c "build.sh")
                     [(str "when-file " record "/fail-build") "exit 1" "end"
                      (str "when-file " record "/capture")
                      ;; with build-engine, three entries in the run directory: a dot file
                      ;; and a directory, which `mkdir` makes before the arguments given
                      (str "mark " home "/gate-work/" run-name "/.stamp")]
                     (environment-lines c (str record "/env-build")
                                        [["mkdir" (str home "/gate-work/" run-name "/zig")]])
                     ["end" "exit 0"]))
      (git e c git-program ["init" "-q"])
      (git e c git-program ["add" "-A"])
      (git e c git-program ["commit" "-q" "-m" "gate"])
      (assoc c
             :path path
             :git git-program
             :checkout checkout
             :record record
             :log (str record "/log")
             :revision (first (split-lines
                                (get (git e c git-program ["rev-parse" "HEAD"]) :stdout)))))))

;; ---- one run of the gate -------------------------------------------------------------

(defn- restored
  "Puts the stand-ins of what the gate would have restored under WORK. FAIL is the start
  of `order` that exits with 1, or nil; with CAPTURE, ownership records its environment."
  [e c work fail capture]
  (let [exits (fn [start argument] (if (= start fail) (failing argument) []))
        ownership-directory (str work "/content-addressed-store.out/content-addressed-store-testkit/ownership")]
    (place e c (str work "/" run-name "/build-engine") "hlab-build"
           (concat (recording c "E0")
                   (exits "E0 store-create" "store-create")
                   (exits "E0 sexp-lang" "sexp-lang")
                   (exits "E0 content-addressed-store" "content-addressed-store")
                   (exits "E0 build" (str work "/build.out"))
                   ["exit 0"]))
    (place e c (str work "/build.out/build-cli/hlab-build") "hlab-build"
           (concat (recording c "E1")
                   (exits "E1 package" "package")
                   (exits "E1 test" "test")
                   ["exit 0"]))
    (place e c ownership-directory "ownership"
           (concat (recording c "ownership")
                   ["here here"]
                   (cond
                     (= fail "ownership") ["exit 1"]
                     capture (environment-lines c (str (get c :record) "/env-ownership") [])
                     :else ["exit 0"])))
    (place e c (str work "/test.out/test-testkit/checks") "checks"
           (concat (recording c "checks")
                   (mapcat (fn [suite] (exits (str "checks " suite) suite)) suites)
                   ["exit 0"]))
    (place e c (str work "/test.out/test-cli/command") "test-command"
           (concat (recording c "test-command")
                   (exits "test-command alpha:first" "alpha:first")
                   (exits "test-command gamma:third" "gamma:third")
                   ["exit 0"]))))

(defn- gate [e c work]
  (t/run e
         {:arguments ["/bin/sh" (str (get c :checkout) "/bootstrap/gate.sh") work]
          :directory "work"
          :environment {"PATH" (get c :path)}
          :input nil}
         command-timeout-ms))

(defn- entries
  "The starts recorded in the log, each as [tag argument...]."
  [e c]
  (reduce (fn [found line]
            (if (starts-with? line "@")
              (conj found [(subs line 1)])
              (conj (pop found) (conj (peek found) line))))
          []
          (split-lines (text e c (get c :log)))))

(defn- option [arguments name]
  (second (drop-while (fn [argument] (not= argument name)) arguments)))

(defn- identity-of [[tag & arguments]]
  (case tag
    "E0" (str "E0 " (if (= "store-create" (first arguments))
                      "store-create"
                      (option arguments "--product")))
    "E1" (str "E1 " (option arguments "--product"))
    "checks" (str "checks " (first arguments))
    "test-command" (str "test-command "
                        (if (contains? (into #{} arguments) "alpha:first")
                          "alpha:first"
                          (last arguments)))
    tag))

(defn- arguments-of [starts start]
  (vec (rest (some (fn [entry] (when (= start (identity-of entry)) entry)) starts))))

(defn- environment-of
  "The environment that a stand-in copied, without what a shell adds to it."
  [e c name]
  (let [hex (t/read-bytes e (str "rec/" name) command-timeout-ms)
        bytes (mapv (fn [i] (subs hex (* 2 i) (+ 2 (* 2 i)))) (range (quot (count hex) 2)))
        digits "0123456789abcdef"
        value (fn [pair]
                (let [at (fn [d] (some (fn [i] (when (= d (subs digits i (inc i))) i)) (range 16)))]
                  (+ (* 16 (at (subs pair 0 1))) (at (subs pair 1 2)))))
        items (reduce (fn [found pair]
                        (if (= pair "00")
                          (conj found "")
                          (conj (pop found) (str (peek found) (from-codepoints [(value pair)])))))
                      [""]
                      bytes)]
    (as-set (remove (fn [item]
                   (or (= item "")
                       (some (fn [name] (starts-with? item name))
                             ["PWD=" "SHLVL=" "OLDPWD=" "_="])))
                 items))))

;; ---- the order and the arguments -----------------------------------------------------

(defn- check-workspace [e c work]
  (is (= "only in A: .git\nonly in A: ignored\n"
         (get (box e ["same-tree" (get c :checkout) (str work "/workspace")]) :stdout))
      "a clean workspace: `git archive HEAD`, unpacked under WORK"))

(defn- check-bootstrap [e c work starts]
  (let [row "the toolchains and E0: build.sh WORK/bootstrap and the three pins"
        clean "with a PATH of the prerequisites alone and tripwires, an empty HOME and TMPDIR"
        path (str work "/path")]
    (is (= [(str work "/bootstrap") "zig-x86_64-linux" "rust-x86_64-linux"
            "ocaml-x86_64-linux"]
           (arguments-of starts "build.sh"))
        row)
    (is (= (as-set ["LC_ALL=C" (str "PATH=" path) (str "HOME=" work "/home")
                 (str "TMPDIR=" work "/tmp")])
           (environment-of e c "env-build"))
        clean)
    (is (= (as-set (map (fn [name] (str path "/" name)) (concat cases/prerequisites compilers)))
           (as-set (map (fn [line] (first (split line " ")))
                     (rest (split-lines (listed e path))))))
        clean)
    (each! [compiler compilers]
      (is (= 99 (get (t/run e {:arguments [(str path "/" compiler)] :directory "."
                               :environment {"PATH" path} :input nil}
                            command-timeout-ms)
                     :exit))
          clean))
    (is (= (str work "/home directory\n") (listed e (str work "/home"))) clean)
    (is (= (str work "/tmp directory\n") (listed e (str work "/tmp"))) clean)))

(defn- check-build-config [e c work]
  (let [row "the build configuration: limits, language library, toolchain roots, PATH, LC_ALL=C"
        lines (split-lines (text e c (str work "/build-config")))
        run (str work "/" run-name)
        with (fn [prefix] (filterv (fn [line] (starts-with? line prefix)) lines))]
    (is (= 10 (count lines)) row)
    (each! [limit ["eval-time-limit-ms " "eval-memory-limit-bytes " "eval-depth-limit "]]
      (is (= 1 (count (with limit))) row))
    (is (= 1 (count (with "language-library "))) row)
    (is (= (as-set [(str "toolchain-root rust " run) (str "toolchain-root ocaml " run)
                 (str "toolchain-root c " run)])
           (as-set (with "toolchain-root ")))
        row)
    (is (= (as-set [(str "environment PATH " work "/path") "environment LC_ALL C"])
           (as-set (with "environment ")))
        row)))

(defn- check-builds [e c work starts]
  (let [one "one store, one index and one scratch directory serve every step"
        same "the builds of the gate are given the same build configuration"
        builds (mapv (fn [start] (arguments-of starts start))
                     ["E0 sexp-lang" "E0 content-addressed-store" "E0 build"
                      "E1 package" "E1 test"])
        created (arguments-of starts "E0 store-create")
        store (option (first builds) "--store")]
    (is (= "store-create" (first created)) "the language: E0 store-create")
    (is (= store (option created "--store")) one)
    (each! [build builds]
      (is (= "build" (first build)) "each build step: E0 or E1 build --product NAME")
      (is (= store (option build "--store")) one)
      (is (= (option (first builds) "--index") (option build "--index")) one)
      (is (= (option (first builds) "--scratch") (option build "--scratch")) one)
      (is (= (str work "/build-config") (option build "--config")) same)
      (is (= (str work "/workspace") (option build "--workspace"))
          "the gate judges the revision: each build is of the workspace"))
    (is (every? (fn [path] (and (string? path) (starts-with? path (str work "/"))))
                [store (option (first builds) "--index") (option (first builds) "--scratch")])
        one)))

(defn- check-ownership [e c work starts]
  (let [row "the restored ownership program, outside any action, in an empty directory"
        host "with the PATH of the host and LC_ALL=C"
        out (option (arguments-of starts "E0 content-addressed-store") "--out")
        here (str work "/ownership")]
    (is (= [] (arguments-of starts "ownership")) row)
    (is (starts-with? (str work "/content-addressed-store.out") out) row)
    (is (= (str here "\n") (text e c (str here "/here"))) row)
    (is (= [(str here " directory") (str here "/here file plain " (inc (count here)))]
           (split-lines (listed e here)))
        row)
    (is (= (as-set [(str "PATH=" (get c :path)) "LC_ALL=C"])
           (environment-of e c "env-ownership"))
        host)))

(defn- check-suites [work starts]
  (let [row "the suites of the test product, with the arguments of verification.md"
        fresh "WORK is, for each suite, a path of its own under the work directory"
        out-of (fn [start] (option (arguments-of starts start) "--out"))
        test-out (out-of "E1 test")
        e1 (str (out-of "E0 build") "/build-cli/hlab-build/hlab-build")
        package (str (out-of "E1 package") "/package-cli/hlab-package/hlab-package")
        command (str test-out "/test-cli/command/test-command")
        cas (str (out-of "E0 content-addressed-store")
                 "/content-addressed-store-testkit/tool/cas-test-tool")
        store (option (arguments-of starts "E1 test") "--store")
        run (str work "/" run-name)
        workspace (str work "/workspace")
        sources (str workspace "/system")
        tracer (str test-out "/test-testkit/tracer/tracer")
        tables (str sources "/test-testkit/tables")
        engine (str test-out "/test-engine")
        backend (str test-out "/test-backend-process")
        expected {"acceptance" [e1 package command run cas tracer workspace]
                  "supervision" [tracer tables (str engine "/supervision/test")]
                  "passes" [tracer tables (str engine "/passes-probe/passes-probe") cas]
                  "small" [tracer (str engine "/projects/test") (str engine "/request/test")
                           (str engine "/plan/test") (str sources "/test-engine")]
                  "runner" [tracer (str test-out "/test-runner/runner/test")]
                  "isolation" [tracer tables (str backend "/isolation/test")
                               (str backend "/relocatable-probe") run workspace store]
                  "vectors" [cas sources]
                  "formats" [cas sources]
                  "tracer" [tracer]
                  "labels" [workspace (str workspace "/bootstrap/gate.labels")
                            (str workspace "/bootstrap/on-demand.labels")]}
        works (mapv (fn [suite] (last (arguments-of starts (str "checks " suite)))) suites)]
    (each! [suite suites]
      (let [given (arguments-of starts (str "checks " suite))]
        (is (= (into [suite] (get expected suite)) (pop given))
            (str row ": " suite))))
    (is (= 10 (count (as-set works))) fresh)
    (is (every? (fn [path] (starts-with? path (str work "/"))) works) fresh)))

(defn- request-of
  "Splits `run --name value ... label ...` into its options and its labels."
  [arguments]
  (loop [left (rest arguments) options {}]
    (if (and (seq left) (starts-with? (first left) "--"))
      (recur (drop 2 left) (assoc options (first left) (second left)))
      {:verb (first arguments) :options options :labels (vec left)})))

(defn- check-requests [e c work starts]
  (let [scenarios (request-of (arguments-of starts "test-command alpha:first"))
        hidden (request-of (arguments-of starts "test-command gamma:third"))
        out-of (fn [start] (option (arguments-of starts start) "--out"))
        build (arguments-of starts "E1 test")
        given (fn [request name] (get (get request :options) name))
        labels "the scenarios of gate.labels, and those of hidden.labels, each once"
        with "with E1 as --hlab-build, the restored hlab-package and the clean workspace"
        shared "the hidden request: the same test command, on the same store"
        own "with a work directory and a directory of passes of its own"
        hides-nothing "a test configuration that hides nothing of the toolchains"
        entries "the run directory of the bootstrap has build-engine and two entries more"
        hides (str "its test configuration is that of step 8 with one line hidden-path more"
                   " for each entry of RUN but build-engine")
        run (str work "/" run-name)]
    (is (= gate-labels (get scenarios :labels)) labels)
    (is (= hidden-labels (get hidden :labels)) labels)
    (each! [request [scenarios hidden]]
      (is (= "run" (get request :verb)) with)
      (is (= (str (out-of "E0 build") "/build-cli/hlab-build/hlab-build")
             (given request "--hlab-build"))
          with)
      (is (= (str (out-of "E1 package") "/package-cli/hlab-package/hlab-package")
             (given request "--hlab-package"))
          with)
      (is (= (str work "/workspace") (given request "--workspace")) with)
      (is (= (get c :revision) (given request "--revision")) with)
      (is (= (str work "/build-config") (given request "--build-config"))
          "the two requests are given the same build configuration")
      (each! [name ["--store" "--index" "--scratch"]]
        (is (= (option build name) (given request name)) shared))
      (is (starts-with? (given request "--passes") (str work "/")) own)
      (is (absent? e (given request "--passes"))
          "the gate gives the test command a new directory of passes")
      (is (= (str (given request "--work") " directory\n") (listed e (given request "--work")))
          own))
    (is (not= (given scenarios "--passes") (given hidden "--passes")) own)
    (is (not= (given scenarios "--work") (given hidden "--work")) own)
    (let [first-config (text e c (given scenarios "--config"))
          second-config (text e c (given hidden "--config"))]
      (is (not (some (fn [line] (starts-with? line "hidden-path "))
                     (split-lines first-config)))
          hides-nothing)
      ;; the direct entries of RUN, so that the two lines cannot be met by an empty run
      (is (= [".stamp" "build-engine" "zig"]
             (filterv (fn [name] (not (includes? name "/")))
                      (map (fn [line]
                             (subs (first (split line " ")) (inc (count run))))
                           (rest (split-lines (listed e run))))))
          entries)
      (is (= (str first-config
                  "hidden-path " run "/.stamp\n"
                  "hidden-path " run "/zig\n")
             second-config)
          hides))))

(defn- logged-lines
  "The lines of the files WORK/*.log."
  [e c work]
  (let [prefix (str work "/")]
    (as-set (mapcat (fn [line]
                   (let [path (first (split line " "))]
                     (if (and (starts-with? path prefix) (ends-with? path ".log")
                              (= 1 (count (split (subs path (count prefix)) "/"))))
                       (split-lines (text e c path))
                       [])))
                 (split-lines (listed e work))))))

(deftest prerequisites [host]
  (t/with-environment [e host {} command-timeout-ms]
    (needed e (start-case e))))

(deftest order-and-arguments [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-gate e)
          work (str (get c :root) "/gate-work")
          green "the gate is green when the command exits with status 0"
          steps "the steps, each program started once and in the order of the table"
          kept "it keeps what each program wrote in a file of WORK"]
      (box e ["write" (str (get c :record) "/capture") ""])
      (restored e c work nil true)
      (is (= 0 (get (gate e c work) :exit)) green)
      ;; before check-workspace, which would see a new file of the checkout first
      (is (= "" (get (git e c (get c :git) ["status" "--porcelain" "--untracked-files=all"])
                     :stdout))
          "the checkout after the gate: git status --porcelain --untracked-files=all prints nothing")
      (is (= (str (get c :revision) "\n")
             (get (git e c (get c :git) ["rev-parse" "HEAD"]) :stdout))
          "the checkout after the gate: git rev-parse HEAD prints the revision of before the gate")
      (let [starts (entries e c)]
        (is (= order (mapv identity-of starts)) steps)
        (check-workspace e c work)
        (check-bootstrap e c work starts)
        (check-build-config e c work)
        (check-builds e c work starts)
        (check-ownership e c work starts)
        (check-suites work starts)
        (check-requests e c work starts)
        (let [lines (logged-lines e c work)]
          (each! [tag (map (fn [entry] (first entry)) starts)]
            (is (contains? lines (str "wrote " tag)) kept))
          ;; control: a line that nothing wrote is not found
          (is (not (contains? lines "wrote nobody")) kept)))
      (is (absent? e (str (get c :root) "/rec/host-ran"))
          "it builds nothing: no compiler of the host is started"))))

(defn- clear-log [e c]
  (when-not (absent? e (get c :log))
    (box e ["remove" (get c :log)])))

(defn- stops-at
  "Runs the gate with the start at INDEX of `order` exiting with 1."
  [e c index]
  (let [start (nth order index)
        work (str (get c :root) "/w" index)
        flag (str (get c :record) "/fail-build")]
    (clear-log e c)
    (restored e c work start false)
    (when (= start "build.sh") (box e ["write" flag ""]))
    (let [result (gate e c work)]
      (is (= 1 (get result :exit))
          (str "a step that exits with 1 ends the gate with status 1: " start))
      (is (= (vec (take (inc index) order)) (mapv identity-of (entries e c)))
          (str "a step that fails ends the gate, nothing after it is started: " start)))
    (when (= start "build.sh") (box e ["remove" flag]))))

(deftest failure-before-the-suites [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-gate e)
          tar (str (get c :path) "/tar")
          work (str (get c :root) "/w-tar")
          row "a step that exits with 1 ends the gate with status 1: the clean workspace"]
      ;; step 1 has no stand-in of the repository: tar, which unpacks, fails
      (box e ["rename" tar (str tar ".host")])
      (stand-in e c "tar" ["exit 1"])
      (restored e c work nil false)
      (is (= 1 (get (gate e c work) :exit)) row)
      (is (absent? e (get c :log)) row)
      (box e ["remove" tar (str tar ".plan") ";" "rename" (str tar ".host") tar])
      (each! [index (range 8)]
        (stops-at e c index)))))

(deftest failure-from-the-suites [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-gate e)]
      (each! [index (range 8 (count order))]
        (stops-at e c index)))))

(defn- refused [e c work row]
  (let [result (gate e c work)
        stderr (get result :stderr)]
    (is (= 2 (get result :exit)) row)
    (is (= 1 (count (split-lines stderr))) row)
    (is (absent? e (get c :log)) row)
    (is (absent? e (str (get c :record) "/host-ran")) row)))

(deftest refusals [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-gate e)
          checkout (get c :checkout)
          work (str (get c :root) "/refused")
          ignore (str checkout "/.gitignore")
          untracked (str checkout "/new")
          dirty "it refuses to start on a checkout with changes that are not committed"
          inside "it refuses to start on a WORK inside the checkout"
          missing "it refuses to start when a program of the host is missing"
          control "control: the same checkout, PATH and WORK, with nothing wrong, start"]
      (box e ["write" untracked "x\n"])
      (refused e c work (str dirty ": untracked file"))
      (git e c (get c :git) ["add" "new"])
      (refused e c work (str dirty ": staged file"))
      (git e c (get c :git) ["rm" "-q" "--cached" "new"])
      (box e ["remove" untracked ";" "write" ignore "ignored\nmore\n"])
      (refused e c work (str dirty ": modified file"))
      (box e ["write" ignore "ignored\n"])
      (refused e c (str checkout "/work") inside)
      (refused e c checkout inside)
      (each! [name (into cases/prerequisites (into ["git" "ln"] only-looked-for))]
        (let [program (str (get c :path) "/" name)
              away (str program ".away")]
          (box e ["rename" program away])
          (refused e c work (str missing ": " name))
          (box e ["rename" away program])))
      (restored e c work nil false)
      (is (= 0 (get (gate e c work) :exit)) control)
      (is (= order (mapv identity-of (entries e c))) control))))
