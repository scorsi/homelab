(ns package.case.install-faults
  (:require [package.cases :as p]
            [sexp-lang.string :refer [ends-with? includes? join split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

; Classified from the full normal traces. Anything new needs a decision here.
(def injected
  #{"access" "chmod" "close" "connect" "dup2" "execve" "fchmod" "fchmodat" "fcntl" "fstat"
    "fsync" "getdents64" "ioctl" "linkat" "lseek" "mkdir" "newfstatat" "openat" "pread64"
    "read" "readlink" "recvmsg" "renameat2" "rmdir" "sendto" "statx" "umask" "unlink" "unlinkat"
    "write" "writev"})
(def set-aside
  #{"arch_prctl" "brk" "exit_group" "getpgrp" "getpid" "getppid" "getrandom" "getresgid"
    "getresuid" "mmap" "mprotect" "poll" "prlimit64" "rseq" "rt_sigaction" "rt_sigprocmask"
    "set_robust_list" "set_tid_address" "sigaltstack" "socket" "uname"})

(def operation-ms p/operation-timeout-ms)
(def mkdir-calls #{"mkdir" "mkdirat"})
(def stdout-calls #{"write" "writev"})
(defn- stdout-write? [call fd]
  (and (contains? stdout-calls call) (starts-with? fd "1<")))

(def opening-calls (into #{} p/opening-calls))
(def tree-read-calls (into opening-calls ["read" "readv" "pread64" "preadv" "preadv2"]))
(def io-suffix ": Input/output error")
(def tree-read-row "a tree that cannot be read is refused before any staging")
(def report-row "P/root is there and whole")
(def published-row "the root is published whole")
(def residue-row "nothing is left that is not reported")
(def install-open-row "a directory that was just made is removed")
(def candidate-open-row "the first opening of the private directory after its mkdir")
(def candidate-store-row "the store is the same tree")
(def candidate-left-row "an entry is left in PRIVATE only when the status is 1 and it is reported")

; Only spaces outside the tracer's quoted fields separate arguments.
(defn- after-quote [text start]
  (loop [from (inc start)]
    (let [closing (index-of text "\"" from)
          escape (index-of text "\\" from)]
      (if (and escape (or (nil? closing) (< escape closing)))
        (recur (+ escape 2))
        (if closing (inc closing) (count text))))))

(defn- arguments-of [text]
  (let [length (count text)]
    (loop [start 0 fields []]
      (if (>= start length)
        fields
        (let [space (index-of text " " start)
              opening (index-of text "\"" start)
              stop (or (if (and opening (or (nil? space) (< opening space)))
                         (index-of text " " (after-quote text opening))
                         space)
                       length)]
          (recur (inc stop) (conj fields (subs text start stop))))))))

(defn- path-of [field]
  (cond
    (and (starts-with? field "\"") (ends-with? field "\""))
    (subs field 1 (dec (count field)))
    (ends-with? field "\">")
    (let [[fd path] (split field "<\"" 2)]
      (when (and path (integer? (parse-number fd))) (subs path 0 (- (count path) 2))))))

(defn- at-path [fields]
  (let [base (path-of (first fields))
        path (path-of (second fields))]
    (when path (if (starts-with? path "/") path (str base "/" path)))))

(defn- created-path [call fields]
  (if (= call "mkdirat") (at-path fields) (path-of (first fields))))

(defn- directory-open? [call fields staging]
  (when (and staging (contains? opening-calls call))
    (let [path (if (= call "open") (path-of (first fields)) (at-path fields))
          given (nth fields (if (= call "open") 1 2))
          flags (parse-number (first (split given "/")))]
      (and (= staging path) (integer? flags) (odd? (quot flags 65536))))))

(defn- tree-object? [prefix path]
  (and (starts-with? path prefix)
       (let [[bucket name & rest] (split (subs path (count prefix)) "/")]
         (and name (empty? rest) (= 2 (count bucket))
              (starts-with? name "b3:") (= 67 (count name))))))

(defn- rule-for [call occurrence]
  (str "0:" call ":" occurrence ":error=EIO"))

(defn- returned-tree-indexes [lines prefix]
  ; A restarted call's exit belongs to its original enter, not to a new occurrence.
  (loop [remaining (seq lines) entered nil interrupted nil indexes #{}]
    (if-let [line (first remaining)]
      (let [[event _ index status value] (split line " " 5)
            entered (case event "enter" index "again" interrupted entered)
            exit? (= event "exit")
            interrupted (if (and exit? (= status "error") (starts-with? value "ERESTART"))
                          entered interrupted)
            path (when (and exit? (= status "ok") (ends-with? value "\">")) (path-of value))]
        (recur (next remaining) entered interrupted
               (if (and path (tree-object? prefix path)) (conj indexes entered) indexes)))
      indexes)))

(defn- discover [lines prefixes store install?]
  (let [places (for [line lines
                     :let [[event place] (split line " " 3)]
                     :when (= event "process")]
                 place)
        tree-prefix (str store "/objects/tree/")
        returned-trees (returned-tree-indexes lines tree-prefix)]
    (is (= ["0"] (vec places)) "the normal run has the place 0 alone")
    (reduce
      (fn [{:keys [counts staging initial-open] :as found} line]
        (let [[event _ index call args] (split line " " 5)]
          (if (not= event "enter")
            found
            (let [occurrence (inc (get counts call 0))
                  found (assoc-in found [:counts call] occurrence)]
              (cond
                (contains? set-aside call) found
                (contains? injected call)
                (let [fields (arguments-of args)
                      created (when (contains? mkdir-calls call) (created-path call fields))
                      starts (and (not staging) created
                                  (some (fn [prefix] (starts-with? created prefix)) prefixes))
                      tree (or (and (contains? opening-calls call) (contains? returned-trees index))
                               (some (fn [field] (when-let [path (path-of field)]
                                                 (tree-object? tree-prefix path)))
                                     fields))
                      tree-read (and tree (contains? tree-read-calls call))
                      site {:call call :rule (rule-for call occurrence)
                            :tree-read? tree-read :preflight-tree-read? (and install? (not staging) tree-read)
                            :stdout-write? (stdout-write? call (first fields))
                            :directory-read? (= call "getdents64")}
                      found (if (and (not initial-open) (directory-open? call fields staging))
                              (assoc found :initial-open site)
                              found)
                      found (if starts (assoc found :staging created) found)]
                  (if (or staging starts (get site :directory-read?) (and install? tree))
                    (update found :sites conj site)
                    found))
                :else (is false (str "a call of the normal trace is in neither list: " call)))))))
      {:counts {} :sites []}
      lines)))

(defn- matrix [log traced prefixes store install?]
  (let [{:keys [sites staging initial-open]} (discover (get traced :lines) prefixes store install?)
        read-key (if install? :preflight-tree-read? :tree-read?)
        reads (count (filter (fn [site] (get site read-key)) sites))
        listings (count (filter (fn [site] (get site :directory-read?)) sites))
        reports (count (filter (fn [site] (get site :stdout-write?)) sites))]
    (is staging "the normal run has a staging mkdir")
    (is (pos? (count sites)) "the normal run has injection sites")
    (is (pos? reads) "the normal run has at least one tree read")
    (is (pos? listings) "the normal run has at least one getdents64")
    (when install?
      (is (pos? reports) "one site at least that is a write or a writev on the descriptor 1"))
    (is (some? initial-open) "the normal run opens its newly made staging directory")
    (t/log log (str (count sites) " sites; " reads " tree reads; " listings " getdents64; "
                    reports " writes on descriptor 1"))
    {:sites sites :initial-open initial-open}))

(defn- outcome [e c tag calls {:keys [rule]} args]
  (p/for-row (or rule tag)
    (fn [] (p/fault-trace e c tag calls rule args))))

(defn- applied-index [lines rule]
  (let [applied (keep (fn [line]
                        (when (starts-with? line "rule 0 ")
                          (let [[_ _ index written] (split line " " 4)]
                            (when (= rule written) index))))
                      lines)]
    (when (and (= 1 (count applied))
               (not-any? (fn [line] (starts-with? line "unused ")) lines))
      (first applied))))

(defn- failed-stdout-write? [lines index]
  (let [prefix (str "enter 0 " index " ")]
    (some (fn [line]
            (when (starts-with? line prefix)
              (let [[call fd] (split (subs line (count prefix)) " " 3)]
                (stdout-write? call fd))))
          lines)))

(defn- diagnostic? [stderr prefix match-tail?]
  (and (string? stderr)
       (some (fn [line] (and (starts-with? line prefix) (match-tail? line)))
             (split-lines stderr))))

(defn- io-diagnostic? [stderr prefix]
  (diagnostic? stderr prefix (fn [line] (ends-with? line io-suffix))))

(defn- entry-reported? [stderr code path]
  (let [prefix (str "error " code " cannot remove " path ": ")]
    (diagnostic? stderr prefix (fn [line] (> (count line) (count prefix))))))

(defn- children [e parent]
  (let [entries (p/listing e [parent])
        prefix (str parent "/")]
    (is (= [parent "directory"] (first entries)) (str "the parent is a directory: " parent))
    (filterv (fn [[path _]] (not (includes? (subs path (count prefix)) "/"))) (rest entries))))

(defn- first-unreported [entries stderr code status row]
  (some (fn [[path _]]
          (when (or (not= 1 status) (not (entry-reported? stderr code path))) (str row ": " path)))
        entries))

(defn- made-directory? [lines]
  (some (fn [line]
          (let [[event _ _ call] (split line " " 5)]
            (and (= event "enter") (contains? mkdir-calls call))))
        lines))

(defn- published-mismatch [e c root entries row]
  (or (when (not= [[root "directory"]] entries) (str row ": the parent holds root alone"))
      (when-let [mismatch (p/for-row row (fn [] (p/installed? e c root (get c :tree))))]
        (str row ": " mismatch))))

(defn- installation-verdict [e c parent site {:keys [run lines]}]
  (let [{:keys [exit stdout stderr]} run
        index (applied-index lines (get site :rule))
        root (str parent "/root")
        entries (children e parent)
        kind (get (into {} entries) root)]
    (or
      (cond
        (nil? index) "the rule was not applied"
        (get site :preflight-tree-read?)
        (when-not (and (= exit 1) (= "" stdout)
                       (diagnostic? stderr "error store " (fn [line] (includes? line "Input/output error")))
                       (not (made-directory? lines)) (empty? entries))
          tree-read-row)
        (failed-stdout-write? lines index)
        (or (when-not (and (= exit 1) (string? stderr)
                           (some (fn [line] (= line "error system Input/output error"))
                                 (split-lines stderr)))
              (str report-row ": the report fails with status 1 and error system Input/output error"))
            (published-mismatch e c root entries report-row))
        (= exit 0) (published-mismatch e c root entries published-row)
        (not= exit 1) (str residue-row ": status 1")
        kind (str residue-row ": a root was left")
        :else (first-unreported entries stderr "install" exit residue-row))
      (when (and (get site :directory-read?)
                 (not (and (= exit 1) (io-diagnostic? stderr "error install "))))
        "for a getdents64: status 1 and an installation I/O diagnostic"))))

(defn- candidate-verdict [e c site {:keys [run lines]} baseline]
  (let [{:keys [exit stdout stderr]} run
        store (get c :store)]
    (cond
      (nil? (applied-index lines (get site :rule))) "the rule was not applied"
      (not= "same\n" (get (p/box e ["same-tree" store (str store ".kept")]) :stdout))
      candidate-store-row
      (not (contains? #{0 1} exit)) "the status is 0 or 1"
      (and (= 0 exit) (not= stdout baseline)) "with 0, standard output is that of the normal run"
      (and (get site :directory-read?)
           (not (and (= 1 exit) (= "" stdout)
                     (or (io-diagnostic? stderr "error index ") (io-diagnostic? stderr "error system ")))))
      "for a getdents64: status 1, empty output and an index or system I/O diagnostic"
      :else (first-unreported (children e (get c :private)) stderr "system" exit candidate-left-row))))

(defn- assert-verdict [row site judge]
  (let [message (p/for-row row judge)]
    (is (nil? message) (str row " [" (get site :rule) "]: " message))))

(defn- check-opening [e parent row code traced]
  (let [{:keys [exit stderr]} (get traced :run)]
    (is (and (= 1 exit) (io-diagnostic? stderr code)
             (empty? (p/for-row row (fn [] (children e parent)))))
        (str row ": " stderr))))

(defn- install-arguments [c parent]
  ["install" "--store" (get c :store) "--candidate" (get c :candidate) "--root" (str parent "/root")])

(defn- install-parent [e c tag]
  (let [parent (str (get c :destination) "/" tag)]
    (p/box e ["mkdir" parent])
    parent))

(defn- prepare-install [e name shared?]
  (let [c (p/start-case e name)
        one (str (get c :dir) "/one")
        two (str (get c :dir) "/two")
        command (str one "/bin/hlab-one")
        other (str two "/bin/other-data")]
    (p/create-store e c)
    (p/box e ["mkdir" (str one "/bin") ";" "write" command "one\n" ";" "mode" "755" command])
    (if shared?
      (do (p/box e ["mkdir" (str two "/bin") ";" "write" other "other data\n"])
          (let [first-tree (p/import e c one)
                second-tree (p/import e c two)
                refs (p/tool e ["candidate" (get c :store) "shared-directory" first-tree second-tree])]
            (p/box e ["copy" other (str one "/bin/other-data")])
            (assoc c :candidate (first (split-lines (get refs :stdout))) :tree (p/import e c one))))
      (do (p/box e ["write" (str one "/data") "data\n"])
          (let [tree (p/import e c one)
                refs (p/tool e ["candidate" (get c :store) "valid" tree])]
            (assoc c :candidate (first (split-lines (get refs :stdout))) :tree tree))))))

(defn- inject-install [e c parent tag site]
  ; A rule line is recorded even when its call is filtered out. Keep entries only
  ; where the verdict needs to see a mkdir or the descriptor of a failed write.
  (let [call (get site :call)
        calls (cond
                (get site :preflight-tree-read?) ["mkdir" "mkdirat"]
                (contains? stdout-calls call) [call]
                :else ["exit_group"])]
    (outcome e c tag calls site (install-arguments c parent))))

(defn- removals [e c log]
  (let [parent (install-parent e c "removals")
        trace (str (get c :dir) "/removals.trace")
        calls ["unlink" "unlinkat" "rmdir"]
        row "one rule at least was applied"
        arguments (concat ["tracer/tracer" "--output" trace "--calls"
                           (join "," (into calls ["mkdir" "mkdirat" "renameat2"]))]
                          (mapcat (fn [call] ["--rule" (rule-for call "1+")]) calls)
                          ["--" (str (p/root e) "/packager/hlab-package")]
                          (install-arguments c parent))
        run (p/for-row row
              (fn [] (t/run e (assoc t/plain-fields :arguments (vec arguments)) operation-ms)))
        lines (p/for-row row (fn [] (split-lines (t/read-file e (p/relative c trace) operation-ms))))
        {:keys [exit stdout stderr]} run
        entries (p/for-row "something stays" (fn [] (children e parent)))]
    (t/log log (str "removals: status " exit ", stdout " (pr-str stdout) ", entries " (pr-str entries)))
    (for [line (concat lines (when (string? stderr) (split-lines stderr)))]
      (t/log log line))
    (is (and (= "tracer 1" (first lines)) (some (fn [line] (starts-with? line "end 0 ")) lines)
             (some (fn [line] (starts-with? line "rule 0 ")) lines))
        row)
    (is (and (= 1 exit) (= "" stdout) (not (contains? (into {} entries) (str parent "/root"))))
        "the installation is refused")
    (is (seq entries) "something stays")
    (let [row "what stays is named"
          mismatch (first-unreported entries stderr "install" exit row)]
      (is (nil? mismatch) (or mismatch row))
      (for [[path _] entries] (t/log log (str row ": " path))))))

(defn- installation-matrix [e c log row]
  (let [parent (install-parent e c "normal")
        clean (outcome e c "normal" nil {} (install-arguments c parent))
        _ (is (= 0 (get-in clean [:run :exit])) (str row ": normal run: " (get-in clean [:run :stderr])))
        _ (is (nil? (p/for-row row (fn [] (p/installed? e c (str parent "/root") (get c :tree)))))
              published-row)
        prefixes [(str parent "/.root.hlab-package-work.") (str parent "/.root.hlab-package-root.")]
        {:keys [sites initial-open]} (matrix log clean prefixes (get c :store) true)]
    (step log "removals" (removals e c log))
    (for [[number site] (map vector (range (count sites)) sites)]
      (let [tag (str "site-" number)
            parent (install-parent e c tag)
            fault (inject-install e c parent tag site)]
        (assert-verdict row site (fn [] (installation-verdict e c parent site fault)))
        (when (= initial-open site) (check-opening e parent install-open-row "error install " fault))))
    initial-open))

(defn- installation-control [e c opening]
  (let [parent (install-parent e c "control-unused")
        unused {:call "getdents64" :rule (rule-for "getdents64" 999999)}
        fault (inject-install e c parent "control-unused" unused)
        row "the rule was not applied"]
    (is (= row (p/for-row row (fn [] (installation-verdict e c parent unused fault)))) row))
  (let [parent (install-parent e c "control-left")
        fault (inject-install e c parent "control-left" opening)
        left (str parent "/left")]
    (check-opening e parent install-open-row "error install " fault)
    (p/box e ["mkdir" left])
    (is (= (str residue-row ": " left)
           (p/for-row residue-row (fn [] (installation-verdict e c parent opening fault))))
        (str residue-row ": control names " left))))

(deftest installation [case log]
  (t/with-environment [e case {} operation-ms]
    (let [c (prepare-install e "installation" false)
          opening (installation-matrix e c log published-row)]
      (step log "control" (installation-control e c opening)))))

(deftest shared-directory [case log]
  (t/with-environment [e case {} operation-ms]
    (let [c (prepare-install e "shared-directory" true)]
      (installation-matrix e c log "two packages that meet in one directory are installed, or removed, whole")
      nil)))

(defn- prepare-candidate [e]
  (let [c (p/small-workspace e (p/start-case e "candidate"))
        repo (str (p/root e) "/repo")
        args (p/candidate-arguments c "/unused-engine" "r1" (get c :private) ["fixture:meta-package"])]
    (p/box e ["write" (str (get c :ws) "/system/fixture/package.sexp")
              (str "(ns package (:require [package.native :as n]))\n"
                   "(def ^{:package/package true} meta-package\n"
                   "  (n/package \"meta-package\" {:build [] :commands [] :requires []}))\n")])
    (p/create-store e c)
    (assoc c :arguments
           (mapv (fn [arg] (if (= arg repo) (get c :ws) arg)) args))))

(defn- candidate-control [e c opening baseline]
  (let [unused {:call "getdents64" :rule (rule-for "getdents64" 999999)}
        fault (outcome e c "control-unused" ["exit_group"] unused (get c :arguments))
        row "the rule was not applied"]
    (is (= row (p/for-row row (fn [] (candidate-verdict e c unused fault baseline)))) row))
  (let [private (get c :private)
        fault (outcome e c "control-left" ["exit_group"] opening (get c :arguments))
        left (str private "/left")]
    (check-opening e private candidate-open-row "error system " fault)
    (p/box e ["mkdir" left])
    (is (= (str candidate-left-row ": " left)
           (p/for-row candidate-left-row (fn [] (candidate-verdict e c opening fault baseline))))
        (str candidate-left-row ": control names " left))))

(deftest candidate [case log]
  (t/with-environment [e case {} operation-ms]
    (let [c (prepare-candidate e)
          args (get c :arguments)
          warm (p/packager e args operation-ms)
          private (get c :private)
          row "the normal run gives the same output as the first and leaves PRIVATE empty"
          _ (is (= 0 (get warm :exit)) (str row ": warm-up: " (get warm :stderr)))
          clean (outcome e c "normal" nil {} args)
          baseline (get warm :stdout)
          _ (is (and (= 0 (get-in clean [:run :exit])) (string? baseline)
                     (= baseline (get-in clean [:run :stdout]))
                     (empty? (p/for-row row (fn [] (children e private))))) row)
          {:keys [sites initial-open]} (matrix log clean [(str private "/hlab-package.")] (get c :store) false)]
      (p/keep-tree e (get c :store))
      (for [[number site] (map vector (range (count sites)) sites)]
        (let [tag (str "site-" number)
              fault (outcome e c tag ["exit_group"] site args)]
          (assert-verdict candidate-store-row site (fn [] (candidate-verdict e c site fault baseline)))
          (when (= initial-open site) (check-opening e private candidate-open-row "error system " fault))
          (for [[path _] (children e private)]
            (p/box e ["rename" path (str (get c :dir) "/" tag "-left-" (last (split path "/")))]))))
      (step log "control" (candidate-control e c initial-open baseline)))))
