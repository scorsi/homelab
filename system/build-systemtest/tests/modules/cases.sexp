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

(def fixtures "repo/system/build-systemtest/fixtures/acceptance/")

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

(defn- last-place
  "The index of the last occurrence of text in line, or nil."
  [line text]
  (loop [found nil from 0]
    (let [place (index-of line text from)]
      (if (nil? place) found (recur place (inc place))))))

(defn- cut-line
  "A line of box list as [path kind], cut where its end is one of the five things that the box says:
  a path may hold spaces, but not the text of a link."
  [line]
  (let [word (some (fn [word] (when (ends-with? line word) word)) [" absent" " directory" " other"])
        place (or (index-of line " link ")
                  (when word (- (count line) (count word)))
                  (last (sort (keep (fn [text] (last-place line text))
                                    [" file plain " " file executable "]))))]
    (is (some? place) (str "a line of box list says what is there: " line))
    [(subs line 0 place) (subs line (inc place))]))

(defn listing
  "The lines of box list for the paths, each as [path kind]."
  [e paths]
  (mapv cut-line (split-lines (printed (box e (into ["list"] paths)) :stdout))))

(defn- absent? [e path]
  (= [[path "absent"]] (listing e [path])))

(defn present?
  "Whether something is at the path."
  [e path]
  (not (absent? e path)))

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
           :waiting-config (str dir "/waiting.config")
           :waiting-toolchain (str dir "/waiting-toolchain")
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

(defn pinned-root
  "RUN, the root of the pinned toolchains from the Rust line of host-config."
  [e]
  (host-value e "toolchain-root rust"))

(defn- executable-file? [e candidate]
  ; box list reports the final link itself. Follow it, with Linux's link-walk bound.
  (loop [path candidate links-left 40]
    (let [line (printed (box e ["list" path]) :stdout)
          link (str path " link ")]
      (cond
        (starts-with? line (str path " file executable ")) true
        (and (pos? links-left) (starts-with? line link))
        (let [target (subs line (count link) (dec (count line)))]
          (recur (if (starts-with? target "/") target (str (parent path) "/" target))
                 (dec links-left)))
        :else false))))

(defn host-program
  "The absolute PATH entry of the first executable file called name in host-config."
  [e name]
  (let [path (some (fn [directory]
                     (let [candidate (str directory "/" name)]
                       (when (executable-file? e candidate) candidate)))
                   (split (host-value e "environment PATH") ":" -1))]
    (is (some? path) (str "the PATH of host-config has a program " name))
    path))

(defn- pinned-compiler [toolchains] (str toolchains "/rust/run.sh"))

(defn- link-arguments [toolchain]
  [(str "-Clinker=" toolchain "/link") "-Clinker-flavor=gcc"])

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

(defn- text-of [lines]
  (apply str (map (fn [line] (str line "\n")) lines)))

(defn- make-toolchain
  "Makes the files of a stand-in toolchain, but the plan of its launcher."
  [e toolchain]
  (let [launcher (str toolchain "/launcher")
        link (str toolchain "/link")]
    (box e ["mkdir" toolchain])
    (box e ["overlay" "box" toolchain])
    (box e ["rename" (str toolchain "/box") launcher])
    (box e ["copy" launcher link])
    (box e ["write" (str link ".plan")
            (str "exec " (pinned-root e) "/rust/driver.sh\n")])))

(defn- write-catalog [e c]
  (box e ["write" (str (get c :ws) "/toolchains.sexp") catalog]))

(defn- write-plan
  "Writes the plan of the launcher of a toolchain: it counts, does the lines before, becomes or runs
  the compiler, by the word start, and does the lines after."
  [e c toolchain before start after]
  (box e ["write" (str toolchain "/launcher.plan")
          (text-of (concat [(str "count " (get c :launches))]
                           before
                           (map (fn [argument] (str "argument " argument))
                                (link-arguments toolchain))
                            [(str start " " (pinned-compiler (pinned-root e)))]
                           after))]))

(defn stand-in-toolchain
  "Makes the toolchain of the case and its catalog, the plan of its launcher having the lines before
  its exec; when the toolchain is there, writes that plan again and nothing else."
  [e c lines]
  (let [toolchain (get c :toolchain)]
    (when (absent? e toolchain)
      (make-toolchain e toolchain)
      (write-catalog e c))
    (write-plan e c toolchain lines "exec" [])
    nil))

(defn launcher-plan
  "Writes the plan of the launcher of toolchain, a path, so that it runs the compiler and goes on:
  the lines before, the compiler, the lines after, of which the last is an exit or an exec."
  [e c toolchain before after]
  (write-plan e c toolchain before "run" after)
  nil)

(defn- uncounted-environment [e c]
  {"PATH" (str (get c :host) ":" (host-value e "environment PATH"))
   "LC_ALL" "C"})

(defn action-environment
  "The variables that the configuration of the case gives an action."
  [e c]
  (let [variables (uncounted-environment e c)]
    (if-let [observe (get c :observe)]
      (assoc variables "PATH" (str observe ":" (get variables "PATH")))
      variables)))

(def config-fields #{:time-ms :memory-bytes :depth :namespaces :toolchain-root})

(defn- namespace-lines [c namespaces]
  (case namespaces
    :fixture (let [repo (str (parent (get c :dir)) "/repo")]
               (into [(str "language-library " repo "/foundation/sexp-lang")]
                     (for [project ["build-engine" "build-rules-c" "build-rules-ocaml"
                                    "build-rules-rust"]]
                       (str "namespace-project " repo "/system/" project))))
    :workspace ["language-library foundation/sexp-lang"]))

(defn- config-with-roots [e c fields roots]
  (let [limit (fn [word field]
                (let [value (get fields field)]
                  (if (nil? value) [] [(str word " " value)])))
        variables (action-environment e c)]
    (box e ["write" (get c :config)
            (text-of (concat ["build-engine-config 3"]
                             (limit "eval-time-limit-ms" :time-ms)
                             (limit "eval-memory-limit-bytes" :memory-bytes)
                             (limit "eval-depth-limit" :depth)
                             (namespace-lines c (get fields :namespaces))
                             (for [[name path] roots] (str "toolchain-root " name " " path))
                             [(str "environment PATH " (get variables "PATH"))
                              (str "environment LC_ALL " (get variables "LC_ALL"))]))])
    nil))

(defn write-config
  "Writes the configuration of the case. fields has each key of config-fields; a limit that is nil is
  left out."
  [e c fields]
  (is (= config-fields (into #{} (keys fields))) "write-config is given each field and no other")
  (config-with-roots e c fields [["rust" (get fields :toolchain-root)]])
  nil)

(defn- pinned-fields [namespaces]
  {:time-ms 60000 :memory-bytes 1073741824 :depth 10000 :namespaces namespaces})

(defn- pinned-roots [roots run]
  (is (and (every? (fn [root] (contains? #{"rust" "c" "ocaml"} root)) roots)
           (= (count roots) (count (into #{} roots))))
      "pinned-toolchains is given distinct roots among rust, c and ocaml")
  (map (fn [name] [name run]) roots))

(defn- observe-compilers [e c run extra]
  (let [observe (str (get c :dir) "/observe")
        exec (str "exec " (host-program e "env"))
        count-line (str "count " (get c :launches))]
    (box e ["mkdir" observe])
    (box e ["overlay" "box" observe])
    (box e ["rename" (str observe "/box") (str observe "/env")])
    (box e ["write" (str observe "/env.plan")
            (text-of (concat (mapcat (fn [argument]
                                       [(str "when-argument " argument) count-line exec "end"])
                                     (into extra [(str run "/rust/distribution/bin/rustc")
                                                  (str run "/ocaml/distribution/ocamlopt.opt")
                                                  "work/tests/caller.c" "work/stub.c"]))
                             [exec]))])
    (assoc c :observe observe)))

(defn- configure-pinned [e c roots namespaces]
  (let [run (pinned-root e)
        bindings (pinned-roots roots run)
        dir (get c :dir)
        c (observe-compilers e (assoc c :toolchain dir) run [])]
    (box e ["overlay" "box" dir])
    (box e ["rename" (str dir "/box") (str dir "/link")])
    (box e ["write" (str dir "/link.plan") (str "exec " run "/rust/driver.sh\n")])
    (config-with-roots e c (pinned-fields namespaces) bindings)
    c))

(defn pinned-toolchains
  "Configures the given roots (strings rust, c, ocaml) and counts launches in the case. Returns the
  case map with :ws at repo/, :observe first on the action PATH, and :toolchain at DIR for DIR/link."
  [e c roots]
  (configure-pinned e (assoc c :ws (str (parent (get c :dir)) "/repo")) roots :workspace))

(defn waiting-toolchain
  "Makes a second toolchain, :waiting-toolchain, whose launcher says that it is there and waits to be
  let go, and :waiting-config, which is the configuration of the case, written before, with that
  toolchain. Writes the catalog when the workspace has none."
  [e c]
  (let [dir (get c :dir)
        toolchain (get c :waiting-toolchain)
        word "toolchain-root rust "
        lines (split-lines (t/read-file e (relative c (get c :config)) operation-timeout-ms))]
    (is (= 1 (count (filter (fn [line] (starts-with? line word)) lines)))
        "the configuration of the case has one toolchain")
    (make-toolchain e toolchain)
    (when (absent? e (str (get c :ws) "/toolchains.sexp"))
      (write-catalog e c))
    (write-plan e c toolchain
                ["here held"
                 (str "pid " dir "/launcher.pid")
                 (str "mark " dir "/ready")
                 (str "wait " dir "/release 60000")
                 (str "when-file " dir "/cancel")
                 "exit 0"
                 "end"]
                "exec" [])
    (box e ["write" (get c :waiting-config)
            (text-of (map (fn [line]
                            (if (starts-with? line word) (str word toolchain) line))
                          lines))])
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
(defn launch-count
  "How many times a launcher of the case was started."
  [e c]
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
  [e c tag run trace requests launches]
  (let [requested (map first requests)
        by-hit (group-by (fn [[verb]] (= verb "hit")) (actions run))
        attempts (get by-hit false)
        key-of (fn [[_ _ _ key]] key)
        launched (remove (fn [[_ trace-name]] (= trace-name "test-run")) requests)
        ran (str (get c :dir) "/host-tool-ran")
        lines (split trace "\n" -1)
        lines (if (= "" (peek lines)) (pop lines) lines)
        trace-row (str tag ": the trace is requests, each with its result")]
    (is (= (count launched) launches)
        (str tag ": the launcher was started once for each request that is not a test run"))
    (is (= (vec requested) (mapv key-of attempts))
        (str tag ": what the report says ran is what was requested, in the order in which it was requested\n" trace))
    (is (not-any? (fn [key] (contains? (into #{} requested) key)) (map key-of (get by-hit true)))
        (str tag ": no hit was requested"))
    (is (absent? e ran) (str tag ": no compiler of the host ran"))
    (is (= (* 2 (count attempts)) (count lines)) (str trace-row "\n" trace))
    (for [[[request result] [verb _ _ key]] (map vector (partition 2 lines) attempts)]
      (let [[_ _ name :as request-fields] (split request " " -1)
            [_ _ _ code :as result-fields] (split result " " -1)
            expected (if (= "failed" verb) ["result" key "error" code] ["result" key "ok"])]
        (is (and (some? name) (not= "" name) (= ["request" key name] request-fields)
                 (or (not= "failed" verb) (and (some? code) (not= "" code)))
                 (= expected result-fields))
            (str trace-row "\n" request "\n" result))))
    (when (= 0 (get run :exit))
      (is (= [] (vec (report-lines run #{"failed" "skipped" "rejected"})))
          (str tag ": a build that passes reports nothing that failed\n" trace)))))

(defn- trace-path [c tag]
  (str (get c :traces) "/" tag ".trace"))

(defn- build-options
  "The options that every build has, each as [option value]."
  [c config trace out]
  [["--config" config] ["--workspace" (get c :ws)] ["--store" (get c :store)]
   ["--index" (get c :index)] ["--scratch" (get c :scratch)] ["--trace" trace] ["--out" out]])

(defn- finished-build
  "The map of a build that has ended, once it is held to what every build is held to."
  [e c tag run out before]
  (let [trace (read-or-empty e c (trace-path c tag))
        requests (requests-of trace)
        launches (- (launch-count e c) before)]
    (check-build e c tag run trace requests launches)
    {:run run :trace trace :requests (mapv first requests) :launches launches :out out}))

(defn build-by
  "Builds with the engine at path, held to the same rules and returning the same map as build.
   A caller may check the raw status before any report or trace is read."
  ([e c path tag options labels timeout]
   (build-by e c path tag options labels timeout identity))
  ([e c path tag options labels timeout check-status]
   (let [out (str (get c :dir) "/" tag ".out")
         before (launch-count e c)
         fixed (apply concat (build-options c (get c :config) (trace-path c tag) out))
         arguments (vec (concat [path "build"] fixed options labels))
         run (t/run e (command arguments) timeout)]
     (check-status run)
     (finished-build e c tag run out before))))

(defn build
  "A build of the labels, held to what every build is held to: the map of :run, its result; :trace,
   the text of its trace; :requests, the keys that it requested; :launches, how many times it started
   the launcher; :out, its output directory."
  [e c tag options labels timeout]
  (build-by e c "built/hlab-build" tag options labels timeout))

(defn entry-path
  "The path of the index entry of a key."
  [c key]
  (str (get c :index) "/entries/" (subs key 0 2) "/" key))

(defn object-path
  "Where the store of the case keeps the object of a reference, KIND,SIZE,b3:HEX."
  [c reference]
  (let [[kind _ id] (split reference "," 3)]
    (is (and (string? id) (starts-with? id "b3:")) (str "a reference of an object: " reference))
    (str (get c :store) "/objects/" kind "/" (subs id 3 5) "/" id)))

(defn files-below
  "The paths of what a build left under path and that is no directory; none when nothing is there."
  [e path]
  (keep (fn [[entry kind]] (when-not (contains? #{"absent" "directory"} kind) entry))
        (listing e [path])))

; 6. An independent compilation.

(defn reproduce
  "The result of compiler with these arguments in the layout of an action that has the files of the
  directory package. compiler is :uncounted, the pinned compiler with the linker of the case, or
  :pinned, the pinned compiler alone."
  [e c compiler package files arguments]
  (let [action (str (get c :scratch) "/action")
        work (str action "/work")
        pinned (pinned-compiler (pinned-root e))
        started (case compiler
                  :uncounted (into [pinned] (link-arguments (get c :toolchain)))
                  :pinned [pinned])]
    (when-not (absent? e action) (box e ["remove" action]))
    (box e ["mkdir" work (str action "/out")])
    (for [file files]
      (let [to (str work "/" file)]
        (box e ["mkdir" (parent to)])
        (box e ["copy" (str package "/" file) to])))
    (t/run e {:arguments (into started arguments)
              :directory (relative c work)
              :environment (uncounted-environment e c)
              :input nil}
           build-timeout-ms)))

; 7. What runs together: programs that one start of the box starts, holds and ends.

; How long a verb of the box waits for a file that a program creates at its start, and for a build:
; bounds that a loaded host does not reach.
(def appears-ms 10000)
(def program-build-ms 90000)

(defn- row-error [row cause]
  (error (ex-category cause) (str row ": " (ex-message cause)) (ex-data cause) cause))

(defn with-row
  "Calls observe without arguments, adding the row's words to any error it raises."
  [row observe]
  (try (observe)
       (catch :default cause (throw (row-error row cause)))))

(defn together
  "The result of one start of the box with these verbs, which exited with status 0. A step is a
  vector, a verb and its arguments, each a string or an integer. Rows are [verb operand row]
  triples for diagnostics of specific verbs (use wait for the timeout of run)."
  ([e steps timeout]
   (t/succeeded
     (t/run e (command (into ["box/box"]
                             (apply concat
                                    (interpose [";"] (map (fn [step] (mapv str step)) steps)))))
            timeout)))
  ([e steps timeout rows]
   (try (together e steps timeout)
        (catch :test/failure cause
          (let [stderr (get-in (ex-data cause) [:result :stderr])
                row (when (string? stderr)
                      (some (fn [[verb operand row]]
                              (when (starts-with? stderr (str "box: " verb " " operand ": ")) row))
                            rows))]
            (throw (if row (row-error row cause) cause)))))))

(defn program
  "What the program that the box started as name, a path, left, in the shape of a result: :exit, or
  :signal, by its name, the other being nil; :stdout and :stderr."
  [e name]
  (let [prefix (str (root e) "/")
        left (fn [ending]
               (t/read-file e (str (subs name (count prefix)) ending) operation-timeout-ms))]
    (is (starts-with? name prefix) (str name " is below the root of the environment"))
    (let [[how value] (split (first (split-lines (left ".status"))) " ")]
      (is (contains? #{"exited" "signaled"} how) (str name ".status says how the program ended"))
      {:exit (when (= how "exited") (parse-number value))
       :signal (when (= how "signaled") value)
       :stdout (left ".out")
       :stderr (left ".err")})))

; Not TAG.out: the box writes the standard output of a program DIR/TAG there.
(defn outputs
  "The output directory of a build of build-command."
  [c tag]
  (str (get c :dir) "/" tag ".outputs"))

(defn build-command
  "The argument vector of a build of the case with the configuration config, a path. An option of
  options that every build has, --trace or --index, takes the place of the case's."
  [c config tag options labels]
  (let [given (into #{} options)
        fixed (remove (fn [[option _]] (contains? given option))
                      (build-options c config (trace-path c tag) (outputs c tag)))]
    (into (into (into ["built/hlab-build" "build"] (apply concat fixed)) options) labels)))

(defn held-to
  "The map that build gives, for a build of build-command that the box ran as DIR/TAG with its own
  trace and output, held to what every build is held to. before is the launch-count that the test
  took before the command."
  [e c tag before]
  (finished-build e c tag (program e (str (get c :dir) "/" tag)) (outputs c tag) before))

(defn- kept-path [path] (str path ".kept"))

(defn- kept-modes-path [path] (str (kept-path path) ".modes"))

(defn- modes [e path]
  (printed (box e ["modes" path]) :stdout))

(defn keep-tree
  "Copies the tree and records all its mode bits beside it, for kept?."
  [e path]
  (together e [["copy" path (kept-path path)]
               ["write" (kept-modes-path path) (modes e path)]]
            operation-timeout-ms)
  nil)

(defn kept?
  "Whether the tree and its modes are unchanged; removes the saved tree and modes."
  [e path]
  (let [snapshot (kept-modes-path path)
        prefix (str (root e) "/")]
    (is (starts-with? snapshot prefix) (str snapshot " is below the root of the environment"))
    (try
      (and (= "same\n" (printed (box e ["same-tree" (kept-path path) path]) :stdout))
           (= (t/read-file e (subs snapshot (count prefix)) operation-timeout-ms) (modes e path)))
      (finally (box e ["remove" (kept-path path) snapshot])))))

; 8. What a command opens and reads, as the tracer sees it.

(defn traced
  "Traces the argument vector with these call names and rule strings. Returns :run (the raw
  result, with the tracer's exit status) and :lines (the lines of DIR/TAG.trace)."
  [e c tag calls rules arguments timeout]
  (let [path (str (get c :dir) "/" tag ".trace")
        flags (concat ["tracer/tracer" "--output" path "--calls" (join "," calls)]
                      (mapcat (fn [rule] ["--rule" rule]) rules))
        run (t/run e (command (into (into (vec flags) ["--"]) arguments)) timeout)
        lines (split-lines (t/read-file e (relative c path) operation-timeout-ms))]
    (is (= "tracer 1" (first lines)) (str tag ": the trace is one of the tracer"))
    (is (some (fn [line] (starts-with? line "end 0 ")) lines)
        (str tag ": the trace sees the command end"))
    {:run run :lines lines}))

(def ^:private opening-calls #{"open" "openat" "openat2" "creat"})
(def ^:private restart-errors #{"ERESTARTSYS" "ERESTARTNOINTR" "ERESTARTNOHAND"
                               "ERESTART_RESTARTBLOCK"})

(defn- hex-digit [digit]
  (let [low (index-of "0123456789abcdef" digit)]
    (or low (index-of "0123456789ABCDEF" digit))))

(defn- trace-bytes [quoted]
  (loop [at 1 bytes []]
    (if (= at (dec (count quoted)))
      bytes
      (let [char (subs quoted at (inc at))]
        (if (= char "\\")
          (let [escape (subs quoted (inc at) (+ at 2))]
            (if (= escape "x")
              (let [high (hex-digit (subs quoted (+ at 2) (+ at 3)))
                    low (hex-digit (subs quoted (+ at 3) (+ at 4)))]
                (is (and high low) (str "hexadecimal escape in " quoted))
                (recur (+ at 4) (conj bytes (+ (* high 16) low))))
              (let [decoded (get {"\"" 34 "\\" 92 "n" 10 "t" 9 "r" 13} escape)]
                (is (some? decoded) (str "known escape in " quoted))
                (recur (+ at 2) (conj bytes decoded)))))
          (recur (inc at) (conj bytes (first (codepoints char)))))))))

(defn- trace-path-text [quoted]
  ; TEXT escapes bytes, whereas the language represents strings as Unicode scalars.
  (let [bytes (trace-bytes quoted)]
    (loop [at 0 points []]
      (if (= at (count bytes))
        (from-codepoints points)
        (let [first-byte (nth bytes at)
              [width first-limit min-point] (cond
                                              (< first-byte 128) [1 128 0]
                                              (< first-byte 224) [2 32 128]
                                              (< first-byte 240) [3 16 2048]
                                              :else [4 8 65536])
              end (+ at width)]
          (is (<= end (count bytes)) (str "complete UTF-8 path in " quoted))
          (let [point (reduce (fn [value at]
                                (let [byte (nth bytes at)]
                                  (is (<= 128 byte 191) (str "UTF-8 continuation in " quoted))
                                  (+ (* value 64) (- byte 128))))
                              (rem first-byte first-limit) (range (inc at) end))]
            (is (and (or (< first-byte 128) (<= 194 first-byte 244))
                     (<= min-point point 1114111) (not (<= 55296 point 57343)))
                (str "UTF-8 path in " quoted))
            (recur end (conj points point))))))))

(defn- descriptor-path [value]
  (let [start (index-of value "<")]
    (is (and (some? start) (ends-with? value ">"))
        (str "an opening returns a descriptor: " value))
    (let [text (subs value (inc start) (dec (count value)))]
      (when-not (= "" text)
        (is (and (starts-with? text "\"") (ends-with? text "\"") (<= 2 (count text)))
            (str "the descriptor target is quoted: " value))
        (trace-path-text text)))))

(defn openings
  "Successful openings in return order, as [place path], with nil for an unresolved descriptor.
  Match an exit to its entry in that process; use the descriptor target, not the argument path."
  [lines]
  (get
    (reduce
      (fn [{:keys [pending interrupted] :as state} line]
        (let [[kind place index field value] (split line " " 5)
              id [place index]]
          (cond
            (or (= kind "enter") (= kind "again"))
            (if (or (contains? opening-calls field)
                    (and (= kind "again") (= field "restart_syscall")
                         (contains? interrupted place)))
              (assoc state :pending (conj pending id)
                           :interrupted (disj interrupted place))
              state)

            (and (= kind "exit") (contains? pending id))
            (let [state (assoc state :pending (disj pending id))]
              (cond
                (= field "ok") (update state :openings conj [place (descriptor-path value)])
                (contains? restart-errors value) (update state :interrupted conj place)
                :else state))

            :else state)))
      {:pending #{} :interrupted #{} :openings []} lines)
    :openings))

(defn write-config-without-toolchains
  "Writes the case configuration with no toolchain roots, for commands that need no toolchain.
   Takes the three limits and :namespaces as write-config does, without :toolchain-root."
  [e c fields]
  (is (= (disj config-fields :toolchain-root) (into #{} (keys fields)))
      "write-config-without-toolchains is given the limits and :namespaces")
  (config-with-roots e c fields []))

; 9. Commands whose result is a file, and the independent readers of those files.

(defn plan
  "Plans labels, returning :run and the effective :actions directory, without asserting success."
  [e c tag options labels timeout]
  (let [out (str (get c :dir) "/" tag ".actions")
        given (into #{} options)
        override (drop-while (fn [option] (not= "--emit-actions" option)) options)
        fixed [["--config" (get c :config)] ["--workspace" (get c :ws)]
               ["--scratch" (get c :scratch)] ["--emit-actions" out]]
        fixed (remove (fn [[option _]]
                        (and (contains? #{"--config" "--workspace" "--emit-actions"} option)
                             (contains? given option))) fixed)]
    {:run (engine e c (vec (concat ["plan"] (apply concat fixed) options labels)) timeout)
     :actions (if (seq override) (second override) out)}))

(defn- report-path [c tag]
  (str (get c :dir) "/" tag ".report"))

(defn artifacts-command
  "The engine arguments for artifacts, omitting the named option and its operand (nil omits none)."
  [c tag consumer labels without]
  (let [out (report-path c tag)
        options (into (pop (build-options c (get c :config) (trace-path c tag) out))
                      [consumer ["--emit" out]])]
    (vec (concat ["artifacts"]
                 (mapcat identity (remove (fn [[option _]] (= without option)) options))
                 labels))))

(defn artifacts
  "Requests the artifacts for the two-argument consumer. Returns the held build result with
  :report in place of :out."
  [e c tag consumer labels timeout]
  (let [before (launch-count e c)
        run (engine e c (artifacts-command c tag consumer labels nil) timeout)]
    (assoc (dissoc (finished-build e c tag run nil before) :out) :report (report-path c tag))))

(defn summarize
  "Summarizes workspace with options, returning :run and :summary; asserts nothing."
  [e c tag workspace options timeout]
  (let [path (str (get c :dir) "/" tag ".summary")]
    {:run (engine e c (into ["summarize" "--config" (get c :config) "--workspace" workspace
                             "--emit" path] options)
                  timeout)
     :summary path}))

(defn- inspector-lines [e verb path]
  (split-lines (printed (inspector e [verb path]) :stdout)))

(defn- blocks [prefix lines]
  (reduce (fn [result line]
            (if (starts-with? line prefix)
              (conj result [line])
              (conj (pop result) (conj (peek result) line))))
          [] lines))

(defn- take-quoted
  "The first inspector text, decoded, and the remainder including any separator."
  [line]
  (is (starts-with? line "\"") (str "inspector text is quoted: " line))
  (loop [at (index-of line "\"" 1)]
    (is (some? at) (str "inspector text has a closing quote: " line))
    (let [slashes (count (take-while (fn [byte] (= byte 92))
                                     (reverse (codepoints (subs line 0 at)))))]
      (if (odd? slashes)
        (recur (index-of line "\"" (inc at)))
        (let [quoted (subs line 0 (inc at))]
          [(if (includes? quoted "\\") (trace-path-text quoted) (subs quoted 1 at))
           (subs line (inc at))])))))

(defn- quoted-field [line prefix]
  (first (take-quoted (subs line (count prefix)))))

(defn- summary-project [lines]
  (let [[name tail] (take-quoted (subs (first lines) (count "project ")))]
    {:name name
     :product (quoted-field tail " product ")
     :targets (mapv (fn [line] (quoted-field line "name ")) (rest lines))}))

(defn- prefixed-lines [prefix lines]
  (filterv (fn [line] (starts-with? line prefix)) lines))

(defn- summary-input [line]
  (let [[path tail] (take-quoted (subs line (count "input ")))
        [_ _ executable _ ref] (split tail " " 5)]
    [path (parse-number executable) ref]))

(defn- summary-entry [lines]
  (let [[target places implementation & fields] lines
        [_ _ _ offset] (split places " ")
        declaration (take-while (fn [line] (not (starts-with? line "dependencies "))) fields)]
    [(quoted-field target "target ")
     {:implementation (quoted-field implementation "implementation ")
      :place (parse-number offset)
      :declaration (vec declaration)
      :dependencies (mapv (fn [line] (quoted-field line "dependency "))
                          (prefixed-lines "dependency " fields))
      :inputs (mapv summary-input (prefixed-lines "input " fields))
      :lines (into [target implementation] fields)}]))

(defn summary
  "Reads an inspector summary: ordered project maps and entries indexed by target label."
  [e path]
  (let [lines (rest (inspector-lines e "summary" path))
        project? (fn [line] (not (starts-with? line "targets ")))]
    {:projects (mapv summary-project (blocks "project " (take-while project? lines)))
     :targets (into {} (map summary-entry (blocks "target " (rest (drop-while project? lines)))))}))

(defn- differing [base head field]
  (let [base (get base :targets)
        head (get head :targets)
        labels (into (into #{} (keys base)) (keys head))]
    (vec (sort (filter (fn [label]
                         (not= (get-in base [label field]) (get-in head [label field])))
                       labels)))))

(defn changed
  "The sorted labels of entries that differ or are missing in either summary."
  [base head]
  (differing base head :lines))

(defn declared
  "The sorted labels with changed or missing declarations in either summary."
  [base head]
  (differing base head :declaration))

(defn closure
  "The sorted labels reachable from labels by reverse dependency edges of either summary."
  [base head labels]
  (let [dependents (reduce (fn [edges [label entry]]
                             (reduce (fn [edges dependency]
                                       (assoc edges dependency (conj (get edges dependency #{}) label)))
                                     edges (get entry :dependencies)))
                           {} (concat (get base :targets) (get head :targets)))
        seeds (into #{} labels)]
    (loop [seen seeds pending (vec seeds)]
      (if (empty? pending)
        (vec (sort seen))
        (let [new (remove (fn [label] (contains? seen label))
                          (get dependents (peek pending) #{}))]
          (recur (into seen new) (into (pop pending) new)))))))

(defn bundle
  "Reads an inspector bundle: a map from target label to the ordered declaration lines."
  [e path]
  (into {}
        (for [[package _ & lines] (blocks "package " (rest (inspector-lines e "bundle" path)))
              :let [[_ tail] (take-quoted (subs package (count "package ")))
                    project (quoted-field tail " project ")]
              [target & declaration] (blocks "target " (take-while
                                                         (fn [line] (not (starts-with? line "exports ")))
                                                         lines))]
          [(str project ":" (quoted-field target "target ")) (vec declaration)])))

(defn report
  "The lines of the artifact report, as the inspector prints them."
  [e path]
  (inspector-lines e "report" path))

(defn reference
  "The blob reference of a regular file, using its listed size and the test tool's hash."
  [e path]
  (let [[[_ kind]] (listing e [path])
        prefix (str "blob," (last (split kind " ")) ",b3:")
        oracle (str (root e) "/reference-oracle")
        tool (fn [args]
               (t/succeeded
                 (t/run e (command (into ["store-tool/cas-test-tool"] args)) operation-timeout-ms)))]
    (is (or (starts-with? kind "file plain ") (starts-with? kind "file executable "))
        (str "reference is of a regular file: " path))
    (is (absent? e oracle) "the independent reference store is fresh")
    ; A command's input is text. Publish in a disposable store to hash arbitrary file bytes.
    (try
      (tool ["create" oracle "1" "b3" "none"])
      (let [ref (first (split-lines (printed (tool ["put-blob" oracle path]) :stdout)))]
        (is (starts-with? ref prefix) (str "the reference has the size of " path ": " ref))
        ref)
      (finally (when (present? e oracle) (box e ["remove" oracle]))))))

(defn same-bytes?
  "Whether the inspector finds the two files equal byte for byte."
  [e a b]
  (= "same\n" (printed (inspector e ["same" a b]) :stdout)))

(defn refused-whole
  "The words of the first observation inconsistent with a whole refusal, or nil."
  [e c built]
  (let [out (get built :out)]
    (cond
      (not= 1 (get-in built [:run :exit])) "the build exits with status 1"
      (not= "" (get built :trace)) "its trace has no line"
      (seq (files-below e (str (get c :index) "/entries"))) "the index has no entry"
      (seq (files-below e (str (get c :store) "/objects"))) "nothing was stored"
      (not= "" (get-in built [:run :stdout])) "its standard output is empty"
      (not (contains? #{[[out "absent"]] [[out "directory"]]} (listing e [out])))
      "nothing is under its output"
      :else nil)))

; 10. Pinned toolchains on fixtures.

(defn- copy-catalog-pins [e c]
  (let [repo (str (parent (get c :dir)) "/repo")
        ws (get c :ws)]
    (together e [["mkdir" (str ws "/bootstrap")]
                 ["copy" (str repo "/bootstrap/pins") (str ws "/bootstrap/pins")]
                 ["copy" (str repo "/toolchains.sexp") (str ws "/toolchains.sexp")]]
              operation-timeout-ms)))

(defn pinned-fixture
  "Configures the given pinned roots for the fixture in :ws and returns the case with its observer."
  [e c roots]
  (copy-catalog-pins e c)
  (configure-pinned e c roots :fixture))

(defn private-rust-root
  "Returns the case with a private :toolchain for Rust, observed launches, and pinned C."
  [e c]
  (let [run (pinned-root e)
        tc (get c :toolchain)
        rust (str tc "/rust")
        catalog (str (get c :ws) "/toolchains.sexp")
        members "(file \"rust/driver.sh\")"]
    (copy-catalog-pins e c)
    (let [original (t/read-file e (relative c catalog) operation-timeout-ms)
          at (index-of original members)]
      (is (some? at) "the pinned catalog declares the Rust driver")
      (let [end (+ at (count members))]
        (box e ["write" catalog (str (subs original 0 end) " (file \"rust/driver.sh.plan\")"
                                     (subs original end))])))
    (together e (concat [["mkdir" (str rust "/distribution") (str tc "/zig") (str tc "/glibc-runtime")]
                         ["overlay" "box" rust]
                         ["rename" (str rust "/box") (str rust "/driver.sh")]
                         ["copy" (str run "/rust/driver.sh") (str rust "/driver-real.sh")]]
                        (for [file ["rust/run.sh" "zig/run.sh" "glibc-runtime/env.sh" "pins"]]
                          ["copy" (str run "/" file) (str tc "/" file)])
                        (for [path ["rust/distribution/bin" "rust/distribution/lib"
                                    "zig/distribution" "glibc-runtime/lib"]]
                          ["link" (str run "/" path) (str tc "/" path)]))
              operation-timeout-ms)
    (let [c (observe-compilers e c run [(str rust "/distribution/bin/rustc")])]
      (config-with-roots e c (pinned-fields :fixture) [["rust" tc] ["c" run]])
      c)))

; 11. OCaml oracles and build observations.

(defn reproduce-in
  "Makes a fresh scratch/action with work and out, copies the mounts, and runs the independent step.
  TO is relative to scratch/action, or an absolute path below it. Returns the command result."
  [e c mounts program arguments]
  (let [action (str (get c :scratch) "/action")
        prefix (str action "/")
        mounts (mapv (fn [[from to]]
                       (let [below (if (starts-with? to prefix) (subs to (count prefix)) to)]
                         (is (not-any? (fn [part] (contains? #{"" "." ".."} part))
                                       (split below "/" -1))
                             (str "the mount is below scratch/action: " to))
                         [from (str prefix below)]))
                     mounts)]
    (when (present? e action) (box e ["remove" action]))
    (box e ["mkdir" (str prefix "work") (str prefix "out")])
    (for [[from to] mounts]
      (do (box e ["mkdir" (parent to)])
          (box e ["copy" from to])))
    (t/run e {:arguments (into [program] arguments)
              :directory (relative c action)
              :environment (action-environment e c)
              :input nil} build-timeout-ms)))

(defn executed-of
  "Action names of the executed lines of label, in report order."
  [built label]
  (vec (keep (fn [[verb target action _]] (when (= [verb target] ["executed" label]) action))
             (actions (get built :run)))))

(defn requests-of-kind
  "Number of requests for this exact kind in the trace."
  [built kind]
  (count (filter (fn [[_ name]] (= kind name)) (requests-of (get built :trace)))))

(defn reference-of
  "The reference of the report's output of label and name, or nil."
  [built label output]
  (some (fn [line]
          (let [[word target name ref] (split line " " 4)]
            (when (= [word target name] ["output" label output]) ref)))
        (split-lines (printed (get built :run) :stdout))))

(defn ocaml-witness
  "Starts a fresh case with the OCaml discovery witness and the pinned Rust and OCaml roots."
  [e name]
  (let [c (start-case e name)
        project (str (get c :ws) "/system/ocaml-witness")]
    (add-fixture e c "ocaml-discovery")
    (box e ["copy" "repo/system/build-engine/tests/fixtures/ocaml-discovery.sexp.in"
            (str project "/build.sexp")])
    (let [c (pinned-fixture e c ["rust" "ocaml"])]
      (create-store e c)
      (assoc c :project project))))

(defn trace-requests
  "The keys requested in a trace at an absolute path, in order; an absent trace has none."
  [e c path]
  (mapv first (requests-of (read-or-empty e c path))))

(defn vector-workspace
  "Places the known-answer fixture in the case's directory. Returns the case with :ws,
   :toolchain and :config at the placed fixture."
  [e c]
  (let [dir (get c :dir)
        fixtures (str (parent dir) "/repo/system/build-engine/tests/vectors")
        workspace (str dir "/workspace")
        toolchain (str dir "/toolchain")
        package (str workspace "/foundation/vectors")
        config (get c :config)]
    (box e ["copy" (str fixtures "/workspace") workspace])
    (box e ["rename" (str package "/build.sexp.in") (str package "/build.sexp")])
    (box e ["mode" "755" (str package "/tool.sh")])
    (box e ["mkdir" toolchain])
    (for [file ["launcher.sh" "driver.sh"]]
      (let [path (str toolchain "/" file)]
        (box e ["copy" (str fixtures "/" file) path])
        (box e ["mode" "755" path])))
    (box e ["copy" (str workspace "/bootstrap/pins/vector/payload.sha256")
            (str toolchain "/snapshot.sha256")])
    (box e ["copy" (str fixtures "/config.in") config])
    (box e ["append" config
            (text-of (conj (namespace-lines c :fixture) (str "toolchain-root rust " toolchain))) "1"])
    (assoc c :ws workspace :toolchain toolchain)))

(defn host-path
  "The PATH of host-config, before a build prepends its observers and stand-ins."
  [e]
  (host-value e "environment PATH"))

(defn observe-arguments
  "Adds exact compiler arguments to the pinned case's launch counter."
  [e c arguments]
  (let [plan (str (get c :observe) "/env.plan")
        previous (t/read-file e (relative c plan) operation-timeout-ms)
        count-line (str "count " (get c :launches))
        exec (str "exec " (host-program e "env"))
        clauses (mapcat (fn [argument] [(str "when-argument " argument) count-line exec "end"])
                        arguments)]
    (box e ["write" plan (str (text-of clauses) previous)])))
