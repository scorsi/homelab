(ns build.cases
  "What the scenarios of docs/cases.md share: the directories of a case, its stand-in toolchain and
  its configuration, the engine under test, and what every build is held to."
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? includes? join last-index-of split split-lines
                                      starts-with?]]
            [sexp-lang.test :refer [is]]
            [test.scenario :as t]))

; A build may start the pinned compiler and linker, whose caches are cold in each action, on a
; loaded host.
(def build-timeout-ms 60000)

(def fixtures "repo/system/build-cli/tests/acceptance/fixtures/")

; 1. The tools of the environment.

(defn- command [arguments]
  (assoc t/plain-fields :arguments arguments))

(defn box
  "The result of the box with these arguments, which exited with status 0."
  [e arguments]
  (t/succeeded (t/run e (command (into ["box/box"] arguments)) operation-timeout-ms)))

(defn inspector
  "The result of the inspector with these arguments, which exited with status 0."
  [e arguments]
  (t/succeeded (t/run e (command (into ["tools/inspector"] arguments)) operation-timeout-ms)))

(defn- printed
  "The text of a stream of a result, which is there: a stream that is no text or that is too long
  is not taken for an empty one."
  [result stream]
  (let [text (get result stream)]
    (is (string? text) (str (name stream) " of the command is a text that can be compared"))
    text))

(defn root
  "The absolute path of the root of the environment."
  [e]
  (first (split (printed (box e ["root"]) :stdout) "\n" 2)))

(defn listing
  "The lines of box list for the paths, each as [path kind]."
  [e paths]
  (mapv (fn [line] (split line " " 2))
        (split-lines (printed (box e (into ["list"] paths)) :stdout))))

(defn- absent? [e path]
  (= [[path "absent"]] (listing e [path])))

; 2. A case and its paths.

(defn- parent [path]
  (subs path 0 (last-index-of path "/")))

(defn relative
  "The environment path, which read-file and :directory take, of an absolute path below the root."
  [c path]
  (let [prefix (str (parent (get c :dir)) "/")]
    (is (starts-with? path prefix) (str path " is below the root of the environment"))
    (subs path (count prefix))))

(defn- read-or-empty [e c path]
  (try (t/read-file e (relative c path) operation-timeout-ms)
       (catch :test/no-file _ "")))

(defn start-case
  "The case of that name: the map of its absolute paths, its directories and its two compilers of the
  host being made."
  [e name]
  (is (not (includes? name "/")) "the name of a case is one component of a path")
  (let [dir (str (root e) "/" name)
        c {:dir dir
           :ws (str dir "/ws")
           :store (str dir "/store")
           :index (str dir "/index")
           :scratch (str dir "/scratch")
           :traces (str dir "/traces")
           :config (str dir "/config")
           :toolchain (str dir "/toolchain")
           :launches (str dir "/launches")
           :host (str dir "/host")}
        host (get c :host)
        plan (str "count " dir "/host-tool-ran\nexit 99\n")]
    (is (absent? e dir) (str "the case " name " is started once"))
    (box e ["mkdir" (get c :ws) (get c :scratch) (get c :traces) host])
    (box e ["overlay" "box" host])
    (box e ["rename" (str host "/box") (str host "/rustc")])
    (box e ["copy" (str host "/rustc") (str host "/cc")])
    (box e ["write" (str host "/rustc.plan") plan])
    (box e ["write" (str host "/cc.plan") plan])
    c))

(defn add-fixture
  "Lays the fixture over the workspace of the case and gives its build files their name."
  [e c fixture]
  (box e ["overlay" (str fixtures fixture) (get c :ws)])
  (for [[path _] (listing e [(get c :ws)]) :when (ends-with? path "/build.sexp.in")]
    (box e ["rename" path (subs path 0 (- (count path) (count ".in")))]))
  nil)

; 3. The configuration and the toolchain.

(defn- host-value
  "The rest of the one line of the configuration of the request that starts with the words start."
  [e start]
  (let [prefix (str start " ")
        lines (filterv (fn [line] (starts-with? line prefix))
                       (split-lines (t/read-file e "host-config" operation-timeout-ms)))]
    (is (= 1 (count lines)) (str "host-config has one line " start))
    (subs (first lines) (count prefix))))

(defn- pinned-compiler [toolchains] (str toolchains "/rust/run.sh"))

(defn- link-arguments [c]
  [(str "-Clinker=" (get c :toolchain) "/link") "-Clinker-flavor=gcc"])

(def box-files ["box-real" "ld-linux-x86-64.so.2" "libc.so.6" "libm.so.6"])

(def catalog
  (str "(toolchain-catalog 2)\n"
       "(toolchain rust (host \"x86_64-linux\") (target \"x86_64-unknown-linux-gnu\")\n"
       "  (location bound) (launcher \"launcher\") (uses)\n"
       "  (members"
       (apply str (for [file (into ["launcher" "launcher.plan" "link" "link.plan"] box-files)]
                    (str " (file \"" file "\")")))
       ")\n"
       "  (pins) (libraries))\n"))

(defn stand-in-toolchain
  "Makes the toolchain of the case and its catalog, the plan of its launcher having the lines before
  its exec; when the toolchain is there, writes that plan again and nothing else."
  [e c lines]
  (let [toolchain (get c :toolchain)
        launcher (str toolchain "/launcher")
        link (str toolchain "/link")
        pinned (host-value e "toolchain-root rust")]
    (when (absent? e toolchain)
      (box e ["mkdir" toolchain])
      (box e ["overlay" "box" toolchain])
      (box e ["rename" (str toolchain "/box") launcher])
      (box e ["copy" launcher link])
      (box e ["write" (str link ".plan") (str "exec " pinned "/rust/driver.sh\n")])
      (box e ["write" (str (get c :ws) "/toolchains.sexp") catalog]))
    (box e ["write" (str launcher ".plan")
            (apply str
                   (map (fn [line] (str line "\n"))
                        (concat [(str "count " (get c :launches))]
                                lines
                                (map (fn [argument] (str "argument " argument)) (link-arguments c))
                                [(str "exec " (pinned-compiler pinned))])))])
    nil))

(defn action-environment
  "The variables that the configuration of the case gives an action."
  [e c]
  {"PATH" (str (get c :host) ":" (host-value e "environment PATH"))
   "LC_ALL" "C"})

(def config-fields #{:time-ms :memory-bytes :depth :namespaces :toolchain-root})

(defn- namespace-lines [c namespaces]
  (case namespaces
    :fixture (let [repo (str (parent (get c :dir)) "/repo")]
               (into [(str "language-library " repo "/foundation/sexp-lang")]
                     (for [project ["build-engine" "build-rules-c" "build-rules-ocaml"
                                    "build-rules-rust"]]
                       (str "namespace-project " repo "/system/" project))))
    :workspace ["language-library foundation/sexp-lang"]))

(defn write-config
  "Writes the configuration of the case. fields has each key of config-fields; a limit that is nil is
  left out."
  [e c fields]
  (is (= config-fields (into #{} (keys fields))) "write-config is given each field and no other")
  (let [limit (fn [word field]
                (let [value (get fields field)]
                  (if (nil? value) [] [(str word " " value)])))
        variables (action-environment e c)]
    (box e ["write" (get c :config)
            (apply str
                   (map (fn [line] (str line "\n"))
                        (concat ["build-engine-config 3"]
                                (limit "eval-time-limit-ms" :time-ms)
                                (limit "eval-memory-limit-bytes" :memory-bytes)
                                (limit "eval-depth-limit" :depth)
                                (namespace-lines c (get fields :namespaces))
                                [(str "toolchain-root rust " (get fields :toolchain-root))
                                 (str "environment PATH " (get variables "PATH"))
                                 (str "environment LC_ALL " (get variables "LC_ALL"))])))])
    nil))

(defn create-store
  "Creates the store of the case, with the test tool of the store."
  [e c]
  (t/succeeded
    (t/run e (command ["store-tool/cas-test-tool" "create" (get c :store) "1" "b3" "none"])
           operation-timeout-ms)))

; 4. What a report, a trace and a diagnostic say.

(defn- report-lines
  "The lines of a report that start with one of the verbs, each as [verb label action key]."
  [run verbs]
  (keep (fn [line]
          (let [[verb label action key] (split line " " 5)]
            (when (contains? verbs verb) [verb label action key])))
        (split-lines (printed run :stdout))))

(defn actions
  "The lines executed, hit, failed and rejected of a report, each as [verb label action key]."
  [run]
  (report-lines run #{"executed" "hit" "failed" "rejected"}))

(defn key-of
  "The key of the line of a report with this verb, label and action, or nil. The verb of a plan is
  action."
  [run verb label action]
  (some (fn [[_ of-label of-action key]]
          (when (= [label action] [of-label of-action]) key))
        (report-lines run #{verb})))

(defn diagnostic
  "The first line of standard error."
  [run]
  (first (split (printed run :stderr) "\n" 2)))

(defn error-code
  "The word after error in the first line of standard error, or nil."
  [run]
  (let [[word code] (split (diagnostic run) " " 3)]
    (when (= word "error") code)))

; 5. The engine.

(defn engine
  "The result of the engine under test with these arguments, whatever it is."
  [e c arguments timeout]
  (t/run e (command (into ["built/hlab-build"] arguments)) timeout))

; The line feeds of the count: split-lines gives one line for an empty text.
(defn- launch-count [e c]
  (dec (count (split (read-or-empty e c (get c :launches)) "\n" -1))))

(defn- requests-of
  "The request lines of a trace, each as [key trace-name]."
  [trace]
  (keep (fn [line]
          (let [[word key trace-name] (split line " " 3)]
            (when (= word "request") [key trace-name])))
        (split-lines trace)))

(defn- check-build
  "What every build is held to."
  [e c tag run requests launches]
  (let [requested (map first requests)
        done (actions run)
        keys-of (fn [wanted?]
                  (keep (fn [[verb _ _ key]] (when (wanted? (= verb "hit")) key)) done))
        launched (remove (fn [[_ trace-name]] (= trace-name "test-run")) requests)
        ran (str (get c :dir) "/host-tool-ran")]
    (is (= (count launched) launches)
        (str tag ": the launcher was started once for each request that is not a test run"))
    (is (= (sort requested) (sort (keys-of not)))
        (str tag ": what the report says ran is what was requested, each once"))
    (is (not-any? (fn [key] (contains? (into #{} requested) key)) (keys-of identity))
        (str tag ": no hit was requested"))
    (is (absent? e ran) (str tag ": no compiler of the host ran"))))

(defn build
  "A build of the labels, held to what every build is held to: the map of :run, its result; :trace,
  the text of its trace; :requests, the keys that it requested; :launches, how many times it started
  the launcher; :out, its output directory."
  [e c tag options labels timeout]
  (let [trace-path (str (get c :traces) "/" tag ".trace")
        out (str (get c :dir) "/" tag ".out")
        before (launch-count e c)
        run (engine e c
                    (into (into ["build" "--config" (get c :config) "--workspace" (get c :ws)
                                 "--store" (get c :store) "--index" (get c :index)
                                 "--scratch" (get c :scratch) "--trace" trace-path "--out" out]
                                options)
                          labels)
                    timeout)
        trace (read-or-empty e c trace-path)
        requests (requests-of trace)
        launches (- (launch-count e c) before)]
    (check-build e c tag run requests launches)
    {:run run :trace trace :requests (mapv first requests) :launches launches :out out}))

; 6. An independent compilation.

(defn reproduce
  "The result of compiler with these arguments in the layout of an action that has the files of the
  directory package. compiler is :uncounted, the pinned compiler with the linker of the case, or
  :pinned, the pinned compiler alone."
  [e c compiler package files arguments]
  (let [action (str (get c :scratch) "/action")
        work (str action "/work")
        pinned (pinned-compiler (host-value e "toolchain-root rust"))
        started (case compiler
                  :uncounted (into [pinned] (link-arguments c))
                  :pinned [pinned])]
    (when-not (absent? e action) (box e ["remove" action]))
    (box e ["mkdir" work (str action "/out")])
    (for [file files]
      (let [to (str work "/" file)]
        (box e ["mkdir" (parent to)])
        (box e ["copy" (str package "/" file) to])))
    (t/run e {:arguments (into started arguments)
              :directory (relative c work)
              :environment (action-environment e c)
              :input nil}
           build-timeout-ms)))
