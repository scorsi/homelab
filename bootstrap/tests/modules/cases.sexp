(ns bootstrap.cases
  "The workspace copy, box and bootstrap scripts shared by the bootstrap's scenarios."
  (:require [sexp-lang.string :refer [ends-with? includes? join split-lines starts-with?]]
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

(defn script
  "Runs tools/NAME.sh in ROOT/work with the given PATH alone; returns the raw command result."
  [e c path name arguments]
  (t/run e
         {:arguments (into ["/bin/sh" (str (get c :bootstrap) "/tools/" name ".sh")] arguments)
          :directory (relative c (get c :work))
          :environment {"PATH" path}
          :input nil}
         command-timeout-ms))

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
        lines (split-lines (get (box e ["list" work]) :stdout))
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

(defn stand-in
  "Installs a named copy of the box launcher and its plan, returning ROOT/path."
  [e c name lines]
  (let [path (str (get c :root) "/path")
        source (str (get c :root) "/box")
        launcher (str path "/" name)
        plan ["write" (str launcher ".plan") (str (join "\n" lines) "\n")]]
    (if (= (str path " absent\n") (get (box e ["list" path]) :stdout))
      (box e (into ["copy" source path ";" "rename" (str path "/box") launcher ";"] plan))
      (box e (into ["copy" (str source "/box") launcher ";"] plan)))
    path))
