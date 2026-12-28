(ns package.cases
  "What the scenarios of docs/cases.md share: the directories of a case, its stores, the command
  under test, the tool, and the judge of what a command wrote."
  (:require [sexp-lang.string :refer [ends-with? includes? join last-index-of split split-lines
                                     starts-with?]]
            [sexp-lang.test :refer [is]]
            [test.scenario :as t]))

; Local setup, a store of a few objects and an installation of a small candidate are small; allow
; 15 seconds per operation for a loaded host.
(def operation-timeout-ms 15000)

; 1. The tools of the environment.

(defn- command [arguments]
  (assoc t/plain-fields :arguments arguments))

(defn box
  "The result of the box with these arguments, which exited with status 0."
  [e arguments]
  (t/succeeded (t/run e (command (into ["box/box"] arguments)) operation-timeout-ms)))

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

(defn- kept-path [path]
  (str path ".kept"))

(defn keep-tree
  "Copies the tree path to path.kept."
  [e path]
  (box e ["copy" path (kept-path path)])
  nil)

(defn kept?
  "Whether box same-tree finds path and path.kept the same; path.kept is removed."
  [e path]
  (let [answer (printed (box e ["same-tree" path (kept-path path)]) :stdout)]
    (box e ["remove" (kept-path path)])
    (= "same\n" answer)))

; 2. A case and its paths.

(defn start-case
  "The case of that name: the map of its absolute paths :dir, :store, :destination, :private,
  :index, :scratch and :trace, its directory, destination/ and private/ being made. No store is
  created, and nothing is at :index, :scratch or :trace."
  [e name]
  (is (not (includes? name "/")) "the name of a case is one component of a path")
  (let [dir (str (root e) "/" name)
        c {:dir dir
           :store (str dir "/store")
           :destination (str dir "/destination")
           :private (str dir "/private")
           :index (str dir "/index")
           :scratch (str dir "/scratch")
           :trace (str dir "/trace")}]
    (is (= [[dir "absent"]] (listing e [dir])) (str "the case " name " is started once"))
    (box e ["mkdir" (get c :destination) (get c :private)])
    c))

(defn relative
  "The environment path, which read-file and :directory take, of an absolute path below the root."
  [c path]
  (let [dir (get c :dir)
        prefix (subs dir 0 (inc (last-index-of dir "/")))]
    (is (starts-with? path prefix) (str path " is below the root of the environment"))
    (subs path (count prefix))))

; 3. The stores and the tool.

(defn store-tool
  "The result of the store's test tool with these arguments, which exited with status 0."
  [e arguments]
  (t/succeeded
    (t/run e (command (into ["store-tool/cas-test-tool"] arguments)) operation-timeout-ms)))

(defn create-store
  "Creates the store of the case."
  [e c]
  (store-tool e ["create" (get c :store) "1" "b3" "none"]))

(defn tool
  "The result of the tool with these arguments, the store's test tool being put after its verb,
  which exited with status 0."
  [e arguments]
  (let [cas (str (root e) "/store-tool/cas-test-tool")]
    (t/succeeded
      (t/run e
             (command (into ["tool/tool" (first arguments) cas] (rest arguments)))
             operation-timeout-ms))))

(defn import
  "The reference of the tree of the directory, an absolute path, put in the store of the case."
  [e c directory]
  (first (split-lines (printed (store-tool e ["import" (get c :store) directory]) :stdout))))

(defn object-path
  "The absolute path of the object of a reference, KIND,SIZE,b3:HEX, in the store of the case."
  [c ref]
  (let [[kind _ id] (split ref ",")]
    (str (get c :store) "/objects/" kind "/" (subs id 3 5) "/" id)))

; 4. The command under test.

(defn- packager-arguments [e arguments]
  (into [(str (root e) "/packager/hlab-package")] arguments))

(defn packager
  "The result of hlab-package with these arguments, an empty environment and no input, whatever
  it is."
  [e arguments timeout]
  (t/run e (command (packager-arguments e arguments)) timeout))

; 5. The judge of writes.

(def writing-calls
  ["creat" "mkdir" "mkdirat" "mknod" "mknodat" "link" "linkat" "symlink" "symlinkat" "rename"
   "renameat" "renameat2" "unlink" "unlinkat" "rmdir" "truncate" "chmod" "fchmod" "fchmodat"
   "fchmodat2"])

(def opening-calls ["open" "openat" "openat2"])

(defn- flag? [flags bit]
  (odd? (quot flags bit)))

; O_CREAT, O_TRUNC, O_APPEND and the own bit of O_TMPFILE.
(def changing-flags [64 512 1024 4194304])

(defn- opening-writes?
  "Whether the opening of these fields of an enter line is counted. The flags are the second last
  field; for openat2 they are the first of three numbers, or a hyphen when they are not given."
  [name fields]
  (let [given (nth fields (- (count fields) 2))]
    (if (= given "-")
      true
      (let [flags (parse-number (first (split given "/")))
            access (rem flags 4)
            changes (some (fn [bit] (flag? flags bit)) changing-flags)
            ; The shell of a launcher opens its terminal so when it starts: O_RDWR, O_NONBLOCK.
            terminal (and (= name "openat")
                          (= "\"/dev/tty\"" (nth fields (- (count fields) 3)))
                          (= access 2)
                          (flag? flags 2048)
                          (not changes))]
        (and (not terminal) (or (not= access 0) (boolean changes)))))))

(defn- counted-line
  "The line of a trace as [name line] when the judge counts it, else nil."
  [line]
  (let [fields (split line " ")]
    (when (= "enter" (first fields))
      (let [name (nth fields 3)]
        (cond
          (some (fn [call] (= call name)) writing-calls) [name line]
          (some (fn [call] (= call name)) opening-calls)
          (when (opening-writes? name fields) [name line])
          :else nil)))))

(defn counted
  "The calls counted by the judge of writes, each as [name line]."
  [lines]
  (vec (keep counted-line lines)))

(defn- trace-writes
  [e c tag options arguments timeout]
  (let [path (str (get c :dir) "/" tag ".trace")
        run (t/run e
                   (command (into (into [(str (root e) "/tracer/tracer") "--output" path "--calls"
                                         (join "," (into writing-calls opening-calls))]
                                        options)
                                  (into ["--"] arguments)))
                   timeout)
        lines (split-lines (t/read-file e (relative c path) operation-timeout-ms))]
    ; A trace that is empty, cut or of a lost process would show no write and prove nothing.
    (is (= "tracer 1" (first lines)) (str tag ": the trace is one of the tracer"))
    (is (some (fn [line] (starts-with? line "end 0 ")) lines)
        (str tag ": the trace sees the command end"))
    {:run run :lines lines :calls (counted lines)}))

(defn traced
  "The run of the argument vector under the tracer, recording all openings on the judge's list.
  Returns :run, :lines of ROOT/NAME/TAG.trace, and :calls counted by the judge as [name line]."
  [e c tag arguments timeout]
  (trace-writes e c tag [] arguments timeout))

(defn traced-packager
  "packager under the tracer with --writing-opens: the map that traced gives."
  [e c tag arguments timeout]
  (trace-writes e c tag ["--writing-opens"] (packager-arguments e arguments) timeout))

; 6. An installation that is refused.

(defn install-refused
  "Installs the candidate from the store of the case, which is refused and writes nothing that
  stays; with traced?, which writes nothing at all. Gives the result of the command."
  [e c tag candidate traced?]
  (let [store (get c :store)
        destination (get c :destination)
        arguments ["install" "--store" store "--candidate" candidate
                   "--root" (str destination "/root")]
        _ (keep-tree e store)
        outcome (if traced?
                  (traced-packager e c tag arguments operation-timeout-ms)
                  {:run (packager e arguments operation-timeout-ms) :calls []})
        run (get outcome :run)]
    (is (= 1 (get run :exit)) (str tag ": the installation is refused: " (get run :stderr)))
    (is (= "" (get run :stdout)) (str tag ": nothing is written on standard output"))
    (is (= [[destination "directory"]] (listing e [destination]))
        (str tag ": no root and no staging directory is left"))
    (is (kept? e store) (str tag ": the store is the same tree as before"))
    (when traced?
      (is (= [] (get outcome :calls))
          (str tag ": the refusal comes before the first write")))
    run))

; 7. An engine that stands in, and a candidate asked of it (package-testkit/README.md, "An engine
; that stands in"). Nothing is built.

(defn stand-in-engine
  "Makes DIR/engine/, the tool under the name hlab-build with its plan of these lines; when the
  directory is there, writes the plan again and nothing else. Gives the path of hlab-build."
  [e c lines]
  (let [directory (str (get c :dir) "/engine")
        engine (str directory "/hlab-build")]
    (when (= [[directory "absent"]] (listing e [directory]))
      (box e ["copy" "tool" directory ";" "rename" (str directory "/tool") engine]))
    (box e ["write" (str engine ".plan") (apply str (map (fn [line] (str line "\n")) lines))])
    engine))

(defn- text-of [lines]
  (str (join "\n" lines) "\n"))

(defn- package-config-text [library extra]
  (text-of (concat ["package-manager-config 1"
                    "eval-time-limit-ms 60000"
                    "eval-memory-limit-bytes 1073741824"
                    "eval-depth-limit 10000"
                    (str "language-library " library)]
                   extra)))

(defn write-configs
  "Writes DIR/package-config, the configuration of the package manager, and DIR/build-config, a
  file that stands for that of the build engine: the stand-in does not read it."
  [e c]
  (box e ["write" (str (get c :dir) "/package-config")
          (package-config-text "foundation/sexp-lang" [])])
  (box e ["write" (str (get c :dir) "/build-config") "not read by the engine that stands in\n"])
  nil)

(defn candidate-arguments
  "The arguments of hlab-package candidate for the engine at this path, on the workspace ROOT/repo
  and the store of the case, with the files that write-configs writes. labels is a vector."
  [c engine revision work labels]
  (let [dir (get c :dir)
        repo (str (subs dir 0 (last-index-of dir "/")) "/repo")]
    (into ["candidate"
           "--config" (str dir "/package-config")
           "--workspace" repo
           "--revision" revision
           "--platform" "x86_64-unknown-linux-gnu"
           "--hlab-build" engine
           "--build-config" (str dir "/build-config")
           "--store" (get c :store)
           "--index" (get c :index)
           "--scratch" (get c :scratch)
           "--trace" (get c :trace)
           "--work" work]
          labels)))

; 8. Candidates and installations of the remaining cases.

(defn- candidate-with-options [c engine options labels]
  (let [arguments (candidate-arguments c engine "r1" (get c :private) [])
        pairs (partition 2 (rest arguments))
        overrides (into {} (map vec (partition 2 options)))
        paths (into {} (for [[option key] [["--workspace" :ws] ["--config" :config]
                                          ["--build-config" :build-config]]
                             :when (contains? c key)]
                         [option (get c key)]))]
    (is (and (even? (count options)) (= (count options) (* 2 (count overrides)))
             (every? (fn [option] (some (fn [[key _]] (= key option)) pairs)) (keys overrides)))
        "candidate options are distinct known option/value pairs")
    (into (into ["candidate"]
                (mapcat (fn [[option value]]
                          [option (get overrides option (get paths option value))])
                        pairs))
          labels)))

(defn candidate
  "Runs candidate, with a vector of explicit option/value overrides, and gives its result."
  [e c engine options labels timeout]
  (packager e (candidate-with-options c engine options labels) timeout))

(defn references
  "The package and candidate references and the publication lines of a candidate or install result."
  [run]
  (reduce
    (fn [refs line]
      (let [[verb subject ref :as fields] (split line " ")]
        (case verb
          "package" (do
                      (is (and (= 3 (count fields)) (not= "" subject) (not= "" ref))
                          (str "a package line holds one label and one reference: " line))
                      (-> refs (assoc-in [:packages subject] ref) (update :lines conj line)))
          (do
            (is (and (= 2 (count fields)) (not= "" subject))
                (str "a " verb " line holds one reference: " line))
            (-> refs (assoc :candidate subject) (update :lines conj line))))))
    {:packages {} :candidate nil :lines []}
    (filter (fn [line] (some (fn [prefix] (starts-with? line prefix))
                             ["package " "candidate " "installed "]))
            (split-lines (printed run :stdout)))))

(defn untouched-engine
  "Returns the stand-in engine path. DIR/seen is absent until the engine is started."
  [e c]
  (stand-in-engine e c [(str "record " (get c :dir) "/seen") "exit 0"]))

(defn node
  "The test tool's lines for this ref in the case store, each split into tab-separated fields."
  [e c ref]
  (mapv (fn [line] (split line "\t"))
        (split-lines (printed (tool e ["node" (get c :store) ref]) :stdout))))

(defn closure
  "The store tool's closure of ref, as a vector of reference strings in its printed order."
  [e store ref]
  (split-lines (printed (store-tool e ["closure" store ref]) :stdout)))

(defn install
  "Runs install of a candidate reference from store into root, and gives its result."
  [e store candidate root timeout]
  (packager e ["install" "--store" store "--candidate" candidate "--root" root] timeout))

(defn installed?
  "The first tree reference or mode mismatch at root, as text, or nil if it is installed correctly."
  [e c root tree]
  (let [entries (split-lines (printed (box e ["list" root]) :stdout))]
    (if (not= (str root " directory") (first entries))
      (str root " is not a directory")
      (let [store (str (get c :dir) "/installed-check-store")
            check (assoc c :store store)
            _ (when (= [[store "absent"]] (listing e [store])) (create-store e check))
            actual (import e check root)]
        (if (not= tree actual)
          (str "tree reference: expected " tree ", found " actual)
          (let [modes (split-lines (printed (box e ["modes" root]) :stdout))]
            (is (= (count entries) (count modes)) (str "the root is the tree, with the documented modes: " root))
            (some (fn [[entry line]]
                    (let [space (last-index-of line " ")
                          path (subs line 0 space)
                          mode (subs line (inc space))
                          expected (cond
                                     (= entry (str path " directory")) "0555"
                                     (starts-with? entry (str path " file executable ")) "0555"
                                     (starts-with? entry (str path " file plain ")) "0444")]
                      (when (not= expected mode)
                        (str "mode of " path ": expected " expected ", found " mode))))
                  (map vector entries modes))))))))

(defn path-of-length
  "The path below base of the given UTF-8 byte length, without making directories."
  [base length]
  (let [bytes (reduce + 0 (map (fn [point]
                                 (cond (< point 128) 1 (< point 2048) 2 (< point 65536) 3 :else 4))
                               (codepoints base)))
        remaining (- length bytes)]
    (is (>= remaining 2) "the path length leaves room for a final component below the base")
    (loop [path base left remaining]
      (if (> left 201)
        (recur (str path "/" (apply str (repeat 199 "d"))) (- left 200))
        (str path "/" (apply str (repeat (dec left) "p")))))))

(defn- fixture-config [e c]
  (let [repo (str (root e) "/repo")
        config (str (get c :dir) "/package-config")]
    (box e ["write" config
            (package-config-text (str repo "/foundation/sexp-lang")
                                 [(str "namespace-project " repo "/system/package-manager")])])
    (assoc c :config config)))

(defn small-workspace
  "Makes DIR/ws with one project, fixture; returns the case with :ws and :config."
  [e c]
  (let [ws (str (get c :dir) "/ws")
        project (str ws "/system/fixture")]
    (box e ["mkdir" project ";" "write" (str project "/build.sexp")
            "(ns build {:project \"fixture\" :product \"fixture\"})\n"])
    (fixture-config e (assoc c :ws ws))))

; 9. Small workspaces for the real engine.

(defn- host-config-value [lines key]
  (let [prefix (str key " ")
        matches (filterv (fn [line] (starts-with? line prefix)) lines)]
    (is (= 1 (count matches)) (str "host-config has one line for " key))
    (subs (first matches) (count prefix))))

(defn- host-config [e]
  (split-lines (t/read-file e "host-config" operation-timeout-ms)))

(defn packaged
  "Copies the packaged fixture and pinned declarations, writes its configurations, creates the
  store and returns the case with :ws, :config, :build-config and :traces."
  [e c]
  (let [repo (str (root e) "/repo")
        dir (get c :dir)
        ws (str dir "/ws")
        traces (str dir "/traces")
        config (str dir "/build-config")
        host (host-config e)]
    (box e ["mkdir" ws (str ws "/bootstrap") traces
            ";" "overlay" (str repo "/system/package-systemtest/fixtures/packaged") ws
            ";" "copy" (str repo "/toolchains.sexp") (str ws "/toolchains.sexp")
            ";" "copy" (str repo "/bootstrap/pins") (str ws "/bootstrap/pins")])
    (for [[path _] (listing e [ws]) :when (ends-with? path "/build.sexp.in")]
      (box e ["rename" path (subs path 0 (- (count path) (count ".in")))]))
    (box e ["write" config
            (text-of
              (concat ["build-engine-config 3"]
                      (for [key ["eval-time-limit-ms" "eval-memory-limit-bytes" "eval-depth-limit"]]
                        (str key " " (host-config-value host key)))
                      [(str "language-library " repo "/foundation/sexp-lang")]
                      (for [project ["build-engine" "build-rules-c" "build-rules-ocaml" "build-rules-rust"]]
                        (str "namespace-project " repo "/system/" project))
                      [(str "toolchain-root ocaml " (host-config-value host "toolchain-root ocaml"))
                       (str "environment PATH " (host-config-value host "environment PATH"))
                       "environment LC_ALL C"]))])
    (create-store e c)
    (fixture-config e (assoc c :ws ws :build-config config :traces traces))))

(defn- trace-text [e c path]
  (if (= [[path "absent"]] (listing e [path]))
    ""
    (t/read-file e (relative c path) operation-timeout-ms)))

(defn real-candidate
  "Runs candidate with engine/hlab-build and a trace named by tag; returns :run and :trace."
  [e c tag options labels timeout]
  (let [trace (str (get c :traces) "/" tag)
        paths (assoc c :trace trace)
        run (candidate e paths (str (root e) "/engine/hlab-build") options labels timeout)]
    {:run run :trace (trace-text e c trace)}))

(defn engine-build
  "Builds labels with engine/hlab-build. Returns :run, :trace and :out (DIR/TAG.restored)."
  [e c tag labels timeout]
  (let [trace (str (get c :traces) "/" tag)
        out (str (get c :dir) "/" tag ".restored")
        run (t/run e (command (into ["engine/hlab-build" "build"
                                     "--config" (get c :build-config) "--workspace" (get c :ws)
                                     "--store" (get c :store) "--index" (get c :index)
                                     "--scratch" (get c :scratch) "--trace" trace "--out" out]
                                    labels))
                   timeout)]
    (is (= 0 (get run :exit)) (str tag ": the build succeeds: " (get run :stderr)))
    {:run run :trace (trace-text e c trace) :out out}))

(defn no-action?
  "Whether neither the engine trace nor stdout reports an action."
  [built]
  (let [has-prefix? (fn [text prefixes]
                      (some (fn [line] (some (fn [prefix] (starts-with? line prefix)) prefixes))
                            (split-lines text)))]
    (and (not (has-prefix? (get built :trace) ["request " "result "]))
         (not (has-prefix? (printed (get built :run) :stdout)
                           ["executed " "failed " "skipped " "rejected "])))))

(defn copy-closure
  "Creates the store to and copies exactly the supplied references into it; returns to."
  [e c references to]
  (let [destination (assoc c :store to)]
    (is (= [[to "absent"]] (listing e [to])) (str "the closure store is new: " to))
    (create-store e destination)
    (for [ref (distinct references)]
      (let [path (object-path destination ref)]
        (box e ["mkdir" (subs path 0 (last-index-of path "/"))
                ";" "copy" (object-path c ref) path])))
    to))

; 10. The declarations, diagnostic lines and write preflights of groups 2 and 3.

(defn for-row
  "Calls f and gives its result; a failure to obtain a row's evidence names the row."
  [row f]
  (try (f)
       (catch :default failure (is false (str row ": " (ex-message failure))))))

(defn empty-package-case
  "Creates a store and configs and writes the package declarations of body after the namespace."
  [e name body]
  (let [c (start-case e name)]
    (create-store e c)
    (write-configs e c)
    (box e ["write" "repo/system/build-engine/package.sexp"
            (str "(ns package (:require [package.core :refer [defpackage]]))\n" body)])
    c))

(defn engine-not-started
  "Requires the record of an untouched engine to be absent."
  [e c]
  (let [path (str (get c :dir) "/seen")
        row "the engine was not started"]
    (is (= [[path "absent"]] (for-row row (fn [] (listing e [path])))) row)))

(defn diagnostic-line?
  "Whether stderr is one LF-terminated diagnostic with the given prefix and suffix."
  [run prefix suffix]
  (let [stderr (get run :stderr)]
    (and (string? stderr) (= 1 (count (split-lines stderr)))
         (starts-with? stderr prefix) (ends-with? stderr (str suffix "\n")))))

(defn refused-before-writing
  "Checks a traced result, or traces packager and then checks it."
  ([judgement status stderr row]
   (let [run (get judgement :run)]
     (is (= status (get run :exit)) (str row ": status " status ": " (get run :stderr)))
     (is (= stderr (get run :stderr)) (str row ": the exact diagnostic"))
     (is (= [] (get judgement :calls)) (str row ": the judge of writes counts no call"))
     run))
  ([e c tag arguments status stderr row]
   (let [judgement (for-row row (fn [] (traced-packager e c tag arguments operation-timeout-ms)))]
     (refused-before-writing judgement status stderr row))))

; 11. The installed pair and the fixture builds of group 3.

(defn candidate-using
  "Runs one named package-manager and engine pair, with the case paths and a trace named by tag."
  [e c tag packager engine options labels timeout]
  (let [trace (str (get c :traces) "/" tag)
        paths (assoc c :trace trace)
        run (t/run e (command (into [packager] (candidate-with-options paths engine options labels)))
                   timeout)]
    {:run run :trace (trace-text e c trace)}))

(defn fixture-actions?
  "Checks action labels against the fixture, matching trace requests and results by their keys."
  [built labels]
  (let [stdout (get-in built [:run :stdout])
        trace (get built :trace)]
    (and (string? stdout) (string? trace)
         (let [events (map (fn [line] (split line " ")) (split-lines stdout))
               traced (map (fn [line] (split line " ")) (split-lines trace))
               reported (for [[verb label] events
                              :when (contains? #{"hit" "executed" "failed" "rejected" "skipped" "output"} verb)]
                          label)
               acted (for [[verb _ _ key] events :when (contains? #{"executed" "failed" "rejected"} verb)]
                       key)
               requests (for [[verb key] traced :when (= "request" verb)] key)
               results (for [[verb key] traced :when (= "result" verb)] key)]
           (and (every? (fn [label] (contains? labels label)) reported)
                (= (sort acted) (sort requests) (sort results)))))))

; 12. Fault matrices need every call in the baseline, and only the evidence calls on replay.

(defn fault-trace
  "Runs hlab-package under the tracer. A nil calls list records the full baseline."
  [e c tag calls rule arguments]
  (let [path (str (get c :dir) "/" tag ".trace")
        argv (concat ["tracer/tracer" "--output" path]
                     (when calls ["--calls" (join "," calls)])
                     (when rule ["--rule" rule])
                     ["--"] (packager-arguments e arguments))
        run (t/run e (command (vec argv)) operation-timeout-ms)
        lines (split-lines (t/read-file e (relative c path) operation-timeout-ms))]
    (is (= "tracer 1" (first lines)) "the trace is one of the tracer")
    (is (some (fn [line] (starts-with? line "end 0 ")) lines) "the trace sees the command end")
    {:run run :lines lines}))
