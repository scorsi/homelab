(ns package.cases
  "What the scenarios of docs/cases.md share: the directories of a case, its stores, the command
  under test, the tool, and the judge of what a command wrote."
  (:require [sexp-lang.string :refer [includes? join last-index-of split split-lines starts-with?]]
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

(defn write-configs
  "Writes DIR/package-config, the configuration of the package manager, and DIR/build-config, a
  file that stands for that of the build engine: the stand-in does not read it."
  [e c]
  (box e ["write" (str (get c :dir) "/package-config")
          (str "package-manager-config 1\n"
               "eval-time-limit-ms 60000\n"
               "eval-memory-limit-bytes 1073741824\n"
               "eval-depth-limit 10000\n"
               "language-library foundation/sexp-lang\n")])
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
