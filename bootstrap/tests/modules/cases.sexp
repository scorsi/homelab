(ns bootstrap.cases
  "The workspace copy, box and bootstrap scripts shared by the bootstrap's scenarios."
  (:require [sexp-lang.string :refer [ends-with? includes? join last-index-of split split-lines
                                     starts-with?]]
            [sexp-lang.test :refer [is]]
            [test.scenario :as t]))

(def command-timeout-ms 60000)
(def ^:private fixtures-path "repo/bootstrap/tests/fixtures")

(defn box
  "Runs one box command at the environment root; returns its result on success."
  [e arguments]
  (t/succeeded
    (t/run e (assoc t/plain-fields :arguments (into ["box/box"] arguments)) command-timeout-ms)))

(defn- root [e]
  (first (split-lines (get (box e ["root"]) :stdout))))

(defn start-case
  "Returns the absolute paths of the case and the host PATH; creates ROOT/work."
  [e]
  (let [home (root e)
        repo (str home "/repo")
        bootstrap (str repo "/bootstrap")
        work (str home "/work")
        prefix "environment PATH "
        config (t/read-file e "host-config" command-timeout-ms)
        paths (filter (fn [line] (starts-with? line prefix)) (split-lines config))]
    (is (= 1 (count paths)) "host-config has exactly one environment PATH line")
    (box e ["mkdir" work])
    {:root home :repo repo :bootstrap bootstrap :fixtures (str home "/" fixtures-path)
     :work work :host (subs (first paths) (count prefix))}))

(defn relative
  "Produces an environment-relative path from an absolute path below the case root."
  [c path]
  (let [prefix (str (get c :root) "/")]
    (is (starts-with? path prefix) (str path " is below the environment root"))
    (subs path (count prefix))))

(defn file-url
  "Makes a literal file URL after checking its path uses only unescaped ASCII characters and /."
  [path]
  (let [punctuation (into #{} (codepoints "._~/-"))]
    (is (every? (fn [byte]
                  (or (<= 65 byte 90) (<= 97 byte 122) (<= 48 byte 57)
                      (contains? punctuation byte)))
                (codepoints path))
        (str "the file URL path needs no encoding: " path))
    (str "file://" path)))

(defn script-with
  "Runs a script named relative to ROOT/repo from ROOT/work with the given environment.
  Returns the raw command result."
  [e c environment file arguments]
  (is (contains? environment "PATH") "the script environment states PATH")
  (t/run e
         {:arguments (into ["/bin/sh" (str (get c :repo) "/" file)] arguments)
          :directory (relative c (get c :work))
          :environment environment
          :input nil}
         command-timeout-ms))

(defn script
  "Runs tools/NAME.sh in ROOT/work with the given PATH alone; returns the raw command result."
  [e c path name arguments]
  (script-with e c {"PATH" path} (str "bootstrap/tools/" name ".sh") arguments))

(defn run-directory
  "Returns the absolute run directory from the Zig line of a successful fetch result."
  [result]
  (let [text (get (t/succeeded result) :stdout)
        prefix "Zig: "
        suffix "/zig/run.sh"
        line (when (string? text)
               (some (fn [line]
                       (when (and (starts-with? line (str prefix "/")) (ends-with? line suffix))
                         line))
                     (split-lines text)))]
    (is (some? line) "the fetch prints Zig: RUN/zig/run.sh")
    (subs line (count prefix) (- (count line) (count suffix)))))

(defn only-run
  "Returns the single direct run.* directory of the given absolute work directory."
  [e work]
  (let [prefix (str work "/run.")
        suffix " directory"
        listing (get (box e ["list" work]) :stdout)
        _ (is (string? listing) (str work " has a readable box listing"))
        lines (split-lines listing)
        runs (keep (fn [line]
                     (when (and (starts-with? line prefix) (ends-with? line suffix))
                       (let [path (subs line 0 (- (count line) (count suffix)))]
                         (when-not (includes? (subs path (count prefix)) "/") path))))
                   lines)]
    (is (= 1 (count runs)) (str work " holds exactly one run.* directory"))
    (first runs)))

(defn write-pin
  "Replaces DIRECTORY with the given [ARTIFACT FILE FIXTURE] entries.
  FIXTURE is relative to bootstrap/tests/fixtures; reads its .digest and writes a local URL.
  Returns the successful box result."
  [e directory artifacts]
  (let [home (root e)
        existing (get (box e ["list" directory]) :stdout)
        writes (for [[artifact file fixture] artifacts]
                 (let [source (str fixtures-path "/" fixture)
                       digest (t/read-file e (str source ".digest") command-timeout-ms)]
                   (is (and (= 65 (count digest)) (ends-with? digest "\n")
                            (every? (fn [byte] (or (<= 48 byte 57) (<= 97 byte 102)))
                                    (codepoints (subs digest 0 64))))
                       (str fixture ".digest contains one lowercase SHA-256 digest"))
                   [";" "write" (str directory "/" artifact ".sha256")
                    (str (subs digest 0 64) "  " file "\n")
                    ";" "write" (str directory "/" artifact ".url")
                    (str (file-url (str home "/" source)) "\n")]))
        prepare (if (= existing (str directory " absent\n"))
                  ["mkdir" directory]
                  ["remove" directory ";" "mkdir" directory])]
    (box e (into prepare (apply concat writes)))))

(defn- plan-verb [launcher lines]
  ["write" (str launcher ".plan") (str (join "\n" lines) "\n")])

(defn stand-in
  "Installs a named copy of the box launcher and its plan, returning ROOT/path."
  [e c name lines]
  (let [path (str (get c :root) "/path")
        source (str (get c :root) "/box")
        launcher (str path "/" name)
        plan (plan-verb launcher lines)]
    (if (= (str path " absent\n") (get (box e ["list" path]) :stdout))
      (box e (into ["copy" source path ";" "rename" (str path "/box") launcher ";"] plan))
      (box e (into ["copy" (str source "/box") launcher ";"] plan)))
    path))

(def prerequisites
  ["sh" "dirname" "realpath" "mkdir" "mktemp" "curl" "sha256sum" "mv"
   "rm" "cp" "cat" "chmod" "tar" "xz" "env" "uname"])

(def ^:private compilers #{"zig" "rustc" "ocamlopt" "cc" "gcc"})

(defn restricted-path
  "Recreates ROOT/tools with only the requested host programs and the compiler tripwires.
  Returns the absolute path of that directory."
  [e c names]
  (let [home (get c :root)
        path (str home "/tools")
        source (str home "/box")
        marker (str home "/host-ran")
        programs (into compilers names)
        copy ["copy" source path ";" "remove" (str path "/box")]
        prepare (if (= (str path " absent\n") (get (box e ["list" path]) :stdout))
                  copy
                  (into ["remove" path ";"] copy))]
    (box e
         (into prepare
               (mapcat (fn [name]
                         (let [launcher (str path "/" name)
                               lines (if (contains? compilers name)
                                       [(str "count " marker) "exit 99"]
                                       [(str "exec-in " (get c :host) " " name)])]
                           (into [";" "copy" (str source "/box") launcher ";"]
                                 (plan-verb launcher lines))))
                       programs)))
    path))

(defn no-host-compiler
  "Asserts with ROW that none of the compiler tripwires was started."
  [e c row]
  (let [marker (str (get c :root) "/host-ran")]
    (is (= (str marker " absent\n") (get (box e ["list" marker]) :stdout)) row)))

(defn- executable-file? [e candidate]
  ;; The box lists the final link itself. Follow it relative to its containing
  ;; directory, with Linux's link-walk bound, without starting the candidate.
  (loop [path candidate links-left 40]
    (let [line (get (box e ["list" path]) :stdout)
          link (str path " link ")]
      (cond
        (starts-with? line (str path " file executable ")) true
        (and (pos? links-left) (starts-with? line link))
        (let [target (subs line (count link) (dec (count line)))]
          (recur (if (starts-with? target "/")
                   target
                   (str (subs path 0 (inc (last-index-of path "/"))) target))
                 (dec links-left)))
        :else false))))

(defn host-program
  "Returns the absolute HOST entry for the first executable regular file named NAME."
  [e c name]
  (let [program (some (fn [directory]
                        (let [candidate (str directory "/" name)]
                          (when (executable-file? e candidate) candidate)))
                      (split (get c :host) ":" -1))]
    (is (some? program) (str "the build configuration of the request has no program " name))
    program))

(defn keep-tree
  "Copies the tree to PATH.kept and records its original modes. Returns nil."
  [e path]
  (let [record (str path ".kept-modes")]
    ;; Write the modes through the box's output file: a checkout's listing can
    ;; exceed the size Linux accepts in a single argument to write.
    (box e ["copy" path (str path ".kept")
            ";" "run" record (str command-timeout-ms) "--" "box/box" "modes" path])
    (let [c {:root (root e)}]
      (is (= "exited 0\n" (t/read-file e (relative c (str record ".status")) command-timeout-ms))
          (str "the modes of " path " were recorded")))
    nil))

(defn- compare-kept [e path mode-view]
  (let [copy (str path ".kept")
        record (str path ".kept-modes")]
    (try
      (and (or (nil? mode-view)
               (let [c {:root (root e)}
                     before (t/read-file e (relative c (str record ".out")) command-timeout-ms)
                     after (get (box e ["modes" path]) :stdout)]
                 (and (string? after) (= (mode-view before) (mode-view after)))))
           (let [listing (get (box e ["list" path]) :stdout)]
             (and (string? listing) (starts-with? listing (str path " directory\n"))))
           (= "same\n" (get (box e ["same-tree" copy path]) :stdout)))
      (finally
        (box e ["remove" copy (str record ".out") (str record ".err")
                (str record ".pid") (str record ".status")])))))

(defn kept?
  "Compares the kept tree and all original modes, then removes the saved state."
  [e path]
  (compare-kept e path identity))

(defn kept-as-recorded?
  "Compares the kept tree as Git records it, then removes the saved state."
  [e path]
  (compare-kept e path nil))

(defn kept-outside?
  "Compares the kept tree and its original modes outside BELOW, then removes the saved state."
  [e path below]
  (compare-kept e path
                (fn [modes]
                  (remove (fn [line]
                            (or (starts-with? line (str below " "))
                                (starts-with? line (str below "/"))))
                          (split-lines modes)))))

(defn- read-for-row [read e c path row]
  (try
    (read e (relative c path) command-timeout-ms)
    (catch :test/no-file _
      (is false (str row ": missing file " path)))))

(defn file-of
  "Returns the text of the absolute PATH; a missing file fails ROW, naming PATH."
  [e c path row]
  (read-for-row t/read-file e c path row))

(defn bytes-of
  "Returns lowercase hexadecimal for the absolute PATH; a missing file fails ROW, naming PATH."
  [e c path row]
  (read-for-row t/read-bytes e c path row))
