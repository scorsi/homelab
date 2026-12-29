(ns build.case.evaluate-effects
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def calls ["open" "openat" "openat2" "creat" "execve" "execveat" "clone" "clone3" "fork" "vfork"])
(def process-calls #{"execveat" "clone" "clone3" "fork" "vfork"})
(def distribution ["" "/hlab-build" "/hlab-build-real" "/ld-linux-x86-64.so.2"
                   "/libc.so.6" "/libm.so.6"])
(def platform-paths #{"/etc/ld.so.cache" "/dev/null" "/dev/tty" "/proc/self/exe"})
(def required-workspace-files ["foundation/content-addressed-store/build.sexp"
                               "foundation/sexp-lang/modules/core.sexp"
                               "system/build-engine/modules/engine.sexp"])

(defn- shell-paths [e c]
  ; Run the host's sh with no arguments or input; first verify that it is the
  ; same executable as the interpreter of the distribution's launcher.
  (let [shell (k/host-program e "sh")
        realpath (k/host-program e "realpath")
        result (t/succeeded
                 (t/run e (assoc t/plain-fields :arguments [realpath shell (str "/bin" "/sh")])
                        operation-timeout-ms))
        [resolved launcher-shell] (split-lines (get result :stdout))]
    (is (and (starts-with? resolved "/") (= resolved launcher-shell))
        "the shell traced for startup is the launcher's interpreter")
    (let [{:keys [run lines]} (k/traced e c "shell" calls [] [shell] operation-timeout-ms)
          paths (mapv second (k/openings lines))]
      (is (= 0 (get run :exit)) (str "the shell exits on empty input: " (get run :stderr)))
      (is (every? string? paths) "all shell startup openings have a resolved path")
      (into #{resolved} paths))))

(defn- workspace-file? [workspace path]
  (and workspace (starts-with? path (str workspace "/"))
       (let [[layer project entry & below] (split (subs path (inc (count workspace))) "/" -1)
             filename (last below)]
         (and (pos? (count layer)) (pos? (count project))
              (or (and (= entry "build.sexp") (empty? below))
                  (and (= entry "modules") (every? (fn [part] (pos? (count part))) below)
                       filename (> (count filename) (count ".sexp"))
                       (ends-with? filename ".sexp")))))))

(defn- directory-lines [e workspace]
  ; Keep the box's directory lines whole. There is no need to parse the sizes
  ; and kinds of every file in the workspace.
  (into #{} (filter (fn [line] (and (ends-with? line " directory")
                                   (nil? (index-of line " link "))))
                    (split (get (k/box e ["list" workspace]) :stdout) "\n"))))

(defn- judge [root workspace directories shell given lines]
  (let [built (str root "/built")
        allowed (into (into (into platform-paths shell) given)
                      (map (fn [suffix] (str built suffix)) distribution))
        expected-execs (mapv (fn [file] ["0" (pr-str (str built "/" file))])
                             ["hlab-build" "ld-linux-x86-64.so.2"])
        fields (mapv (fn [line] (split line " " 5)) lines)
        places (mapv (fn [[_ place]] place)
                     (filter (fn [[kind]] (= kind "process")) fields))
        execs (mapv (fn [line] (subvec (split line " " 3) 1))
                    (filter (fn [line] (starts-with? line "exec ")) lines))
        openings (k/openings lines)
        seen (into #{} (map second openings))
        required (concat given (when workspace
                                 (map (fn [name] (str workspace "/" name))
                                      required-workspace-files)))]
    (vec
      (concat
        (when (not= ["0"] places) [(str "unexpected process places: " places)])
        (when (not= expected-execs execs) [(str "unexpected executions: " execs)])
        (for [[kind place index call] fields
              :when (and (contains? #{"enter" "again"} kind) (contains? process-calls call))]
          (str "unexpected process call: " place " " index " " call))
        (for [[_ path] openings
              :when (not (or (contains? allowed path)
                             (and workspace (contains? directories (str path " directory")))
                             (and path (workspace-file? workspace path))))]
          (if path (str "unexpected opened path: " path) "opening has no resolved path"))
         (for [path required :when (not (contains? seen path))]
           (str "Each file that the command was given is opened: trace lacks an open of " path))))))

(defn- traced-engine [e c root tag arguments]
  (let [{:keys [run lines]} (k/traced e c tag calls []
                                       (into [(str root "/built/hlab-build")] arguments)
                                       operation-timeout-ms)]
    (is (= 0 (get run :exit)) (str tag ": status 0: " (get run :stderr)))
    lines))

(defn- added-opening [lines call args path]
  ; Insert a successful call and return just before the root ends.
  (let [end (last lines)]
    (into (pop lines)
          [(str "enter 0 999999 " call " " args)
           (str "exit 0 999999 ok 8<" (pr-str path) ">")
           end])))

(defn- without-opening [lines path]
  (let [quoted-target (str (pr-str path) ">")
        records (mapv (fn [line] [(split line " " 5) line]) lines)
        ; With these traced calls, only openings return a descriptor target.
        calls (into #{} (for [[[kind place index status value] _] records
                              :when (and (= kind "exit") (= status "ok")
                                         (= quoted-target (second (split value "<" 2))))]
                          [place index]))]
    (vec (for [[[kind place index] line] records
               :when (not (and (contains? #{"enter" "again" "exit"} kind)
                               (contains? calls [place index])))]
           line))))

(defn- place-sentinels
  "Gives the workspace a catalog and a pin that no command of this case may open: the judge sees only
  the openings that succeed, so that they must be there."
  [e workspace]
  (let [pin (str workspace "/bootstrap/pins/sentinel")]
    (k/together e [["mkdir" pin]
                   ["write" (str workspace "/toolchains.sexp") "not a catalog\n"]
                   ["write" (str pin "/MANIFEST.sha256") "not a pin\n"]]
                operation-timeout-ms)))

(deftest evaluate-effects [case-traced log]
  (t/with-environment [e case-traced {} operation-timeout-ms]
    (let [c (k/pinned-toolchains e (k/start-case e "evaluate-effects") [])
          root (k/root e)
          {:keys [dir ws config]} c
          bundle (str dir "/repository.bundle")
          base (str dir "/base.summary")
          head (str dir "/head.summary")
          shell (shell-paths e c)
          _ (place-sentinels e ws)
          directories (directory-lines e ws)
          workspace-options ["--config" config "--workspace" ws]
          evaluate-lines
          (step log "evaluate"
            (let [lines (traced-engine e c root "evaluate"
                                       (into ["evaluate"] (concat workspace-options ["--emit" bundle])))
                  [[_ kind]] (k/listing e [bundle])
                  size (parse-number (last (split kind " ")))]
              (is (and (starts-with? kind "file plain ") (some? size) (pos? size))
                  "evaluate: the bundle is not empty")
              (let [findings (judge root ws directories shell [config bundle] lines)]
                (is (= [] findings)
                    (str "evaluate: the judge finds nothing, the configuration and the bundle "
                         "being the files given: " findings)))
              lines))]
      (step log "describe"
        (let [lines (traced-engine e c root "describe" (into ["describe"] workspace-options))
              findings (judge root ws directories shell [config] lines)]
          (is (= [] findings)
              (str "describe: the judge finds nothing, the configuration alone being given; "
                   "the catalog is not opened: " findings))))
       (let [affected-lines
             (step log "affected"
               (for [summary [base head]]
                 ; Six header bytes and two four-byte empty-list counts.
                 (k/box e ["write-bytes" summary "48424c4406010000000000000000"]))
               (let [lines (traced-engine e c root "affected"
                                          ["affected" "--base-summary" base "--head-summary" head])
                     findings (judge root nil #{} shell [base head] lines)]
                 (is (= [] findings)
                     (str "affected: the judge finds nothing, with the two files given and no workspace: "
                          findings))
                 lines))]
         (step log "judge"
           (let [inside (str ws "/unrelated.txt")
                 outside (str dir "/unrelated.txt")]
             (for [[path call args] [[inside "open" (str (pr-str inside) " 0 0")]
                                     [outside "openat2" (str "-100<" (pr-str root) "> "
                                                             (pr-str outside) " 0/0/0 24")]]]
               (let [_ (k/box e ["write" path ""])
                     findings (judge root ws directories shell [config bundle]
                                     (added-opening evaluate-lines call args path))]
                 (is (= [(str "unexpected opened path: " path)] findings)
                     (str "judge: the judge names each added opening, here " path ": " findings))
                 (t/log log (first findings)))))
           (let [omitted (without-opening affected-lines head)
                 findings (judge root nil #{} shell [base head] omitted)]
             (is (not= affected-lines omitted)
                 "judge: the trace of affected without the opening of its head summary")
             (is (= [(str "Each file that the command was given is opened: trace lacks an open of " head)]
                    findings)
                 (str "judge: the file that was given and not opened is the head summary " head ": " findings))
             (t/log log (first findings))))))))
