(ns build.case.directory-listing-errors
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? last-index-of replace-first split split-lines
                                      starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["chain:other"])
(def sentinels {"/sentinel" "stale root file\n" "/stale/sentinel" "stale nested file\n"})

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- prepare [e c trial glob-seen]
  (let [package (str (get c :ws) "/foundation/chain")
        manifest (str package "/build.sexp")]
    (k/add-fixture e c "producer")
    (k/box e ["mkdir" (str package "/extra")])
    (k/box e ["write" (str package "/extra/value.txt") "glob input\n"])
    (k/box e ["write" manifest
              (-> (text e c manifest)
                  (replace-first ":refer [deftarget]" ":refer [deftarget glob]")
                  (replace-first ":srcs [\"other.rs\"]" ":srcs [\"other.rs\" (glob \"extra/**\")]"))])
    ; The marker is checked after clean. Leave the keyed launcher plan in place for the retries.
    (k/stand-in-toolchain e c [(str "when-file " trial "/scratch/action/work/extra/value.txt")
                              (str "mark " glob-seen)
                              "end"])
    (k/write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                         :namespaces :fixture :toolchain-root (get c :toolchain)})))

(defn- new-trial [e c trial]
  (let [c (assoc c :store (str trial "/store") :index (str trial "/index")
                 :scratch (str trial "/scratch") :traces (str trial "/traces"))
        action (str (get c :scratch) "/action")]
    (k/box e ["mkdir" (str action "/stale") (get c :traces)])
    (for [[file bytes] sentinels]
      (k/box e ["write" (str action file) bytes]))
    (k/create-store e c)
    c))

(defn- traced-build [e c tag rule]
  (let [trace (str (get c :dir) "/" tag ".trace")
        before (k/launch-count e c)
        tracer ["tracer/tracer" "--output" trace "--calls" "getdents64,inotify_add_watch"]
        command (k/build-command c (get c :config) tag [] labels)
        arguments (concat tracer (when rule ["--rule" rule]) ["--"] command)]
    (k/together e [(into ["run" (str (get c :dir) "/" tag) k/program-build-ms "--"] arguments)]
                (+ k/program-build-ms operation-timeout-ms))
    [(if rule
       ; Scratch preparation can fail after a request, before the launch that held-to requires.
       (let [build-trace (str (get c :traces) "/" tag ".trace")]
         {:run (k/program e (str (get c :dir) "/" tag))
          :trace (if (k/present? e build-trace) (text e c build-trace) "")
          :launches (- (k/launch-count e c) before)})
       (k/held-to e c tag before))
     (split-lines (text e c trace))]))

; Tracer arguments here are a descriptor with its path, N<"PATH">, and a watch's "PATH".
; Take the path between the quotes, including any spaces in it.
(defn- directory-argument [args opening closing]
  (let [start (index-of args opening)
        end (last-index-of args closing)]
    (is (and (some? start) (some? end) (< start end)) (str "the listings name a directory: " args))
    (subs args (+ start (count opening)) end)))

(defn- trace-calls [lines]
  (let [fields (map (fn [line] (split line " " 5)) lines)
        returns (into {} (for [[kind place index status value] fields :when (= kind "exit")]
                           [[place index] [status value]]))]
    (for [[kind place index call args] fields :when (= kind "enter")]
      {:place place :index index :call call :args args :returned (get returns [place index])})))

(defn- engine-lines [c lines]
  ; Keep all engine processes. Once the counted launcher starts, its process and descendants
  ; belong to the compiler; their listings are outside the matrix.
  (let [launcher (pr-str (str (get c :toolchain) "/launcher"))
        [compiler engine] (reduce
                            (fn [[compiler engine] line]
                              (let [[kind place value] (split line " " 3)]
                                (cond
                                  (and (= kind "exec") (= value launcher)) [place engine]
                                  (and compiler
                                       (or (= place compiler) (starts-with? place (str compiler "."))))
                                  [compiler engine]
                                  :else [compiler (conj engine line)])))
                            [nil []] lines)]
    (is (some? compiler)
        (str "clean: the launcher is identified in the trace: "
             (filterv (fn [line] (starts-with? line "exec ")) lines)))
    engine))

(defn- classify [calls]
  (second
    (reduce (fn [[watch listings] {:keys [place call args returned]}]
              (if (= call "inotify_add_watch")
                [(directory-argument args "> \"" "\" ") listings]
                (let [directory (directory-argument args "<\"" "\"> ")
                      [status count-read] returned
                      watched? (= directory watch)]
                  (is (= place "0") (str "clean: the listings are at place 0: " directory))
                  (is (and (= status "ok") (some? (parse-number count-read)))
                      (str "clean: the listings have a return value: " directory " " returned))
                  [(when (and watched? (not= count-read "0")) watch)
                   (conj listings [directory (if watched? "watch-coverage-lost" "graph")])])))
            [nil []] calls)))

(defn- verify-failure [e c occurrence [directory code]]
  (let [tag (str "eio-" occurrence)
        rule (str "0:getdents64:" occurrence ":error=EIO")
        [failed lines] (traced-build e c tag rule)
        run (get failed :run)
        listing (get (filterv (fn [{:keys [place call]}] (= ["0" "getdents64"] [place call]))
                              (trace-calls lines))
                     (dec occurrence))
        action (str (get c :scratch) "/action")
        scratch? (or (= action directory) (starts-with? directory (str action "/")))
        out (k/outputs c tag)
        diagnostic (str (if scratch? "error execution chain:other: read directory " (str "error " code " "))
                        directory ": Input/output error\n")
        description (str "failed " tag " at " directory)]
    (is (not-any? (fn [line] (starts-with? line "unused ")) lines)
        (str description ": no unused line"))
    (is (some? listing) (str description ": the trace has the targeted listing"))
    (is (= [(str "rule 0 " (get listing :index) " " rule)]
           (filterv (fn [line] (starts-with? line "rule ")) lines))
        (str description ": the trace has the rule applied"))
    (is (= [directory ["error" "EIO"]]
           [(directory-argument (get listing :args) "<\"" "\"> ") (get listing :returned)])
        (str description ": the trace has the rule applied on that directory"))
    (is (= 1 (get run :exit)) (str description ": status 1: " (get run :stderr)))
    (is (= diagnostic (get run :stderr))
        (str description ": classified as " code "; standard error is one line: " (get run :stderr)))
    (is (not-any? (fn [line] (contains? #{"executed" "hit" "output"} (first (split line " " 2))))
                  (split-lines (get run :stdout)))
        (str description ": the report has no executed, hit or output line"))
    (let [entries (k/listing e [out])]
      (is (or (= [[out "absent"]] entries) (= [[out "directory"]] entries))
          (str description ": nothing under its output: " entries)))
    (is (not-any? (fn [line] (and (starts-with? line "result ") (ends-with? line " ok")))
                  (split-lines (get failed :trace)))
        (str description ": the trace of the build has no result … ok"))
    (is (= 0 (get failed :launches)) (str description ": no launch"))
    (is (not (k/present? e (str (get c :dir) "/host-tool-ran")))
        (str description ": no compiler of the host ran"))
    (when scratch?
      (let [sentinel (str directory "/sentinel")
            expected (get sentinels (str (subs directory (count action)) "/sentinel"))]
        (is (and (some? expected) (= expected (text e c sentinel)))
            (str description ": a directory of the scratch still has its sentinel"))))))

(deftest directory-listing-errors [case-traced log]
  (t/with-environment [e case-traced {} operation-timeout-ms]
    (let [c (k/start-case e "directory-listing-errors")
          trial (str (get c :dir) "/trial")
          glob-seen (str (get c :dir) "/glob-input-seen")
          _ (prepare e c trial glob-seen)
          clean-trial (new-trial e c trial)
          [clean lines] (step log "clean"
                          (let [[clean lines] (traced-build e clean-trial "clean" nil)]
                            (is (= 0 (get-in clean [:run :exit]))
                                (str "clean: status 0: " (get-in clean [:run :stderr])))
                            (is (k/present? e glob-seen)
                                (str "clean: DIR/glob-input-seen is there: "
                                     "the file that the glob names is an input of the action"))
                            [clean lines]))
          key (k/key-of (get clean :run) "executed" "chain:other" "compile")
          listings (step log "classified" (classify (trace-calls (engine-lines c lines))))]
      (is (some? key) "clean: chain:other executed")
      (is (pos? (count listings)) "clean: there is at least one of the listings")
      ; Recreate the trial at the same path each time, so that traced directory names are comparable.
      (k/box e ["remove" trial])
      (for [i (range (count listings))]
        (let [c (new-trial e c trial)
              occurrence (inc i)]
          (step log (str "failed " occurrence) (verify-failure e c occurrence (nth listings i)))
          (step log (str "retried " occurrence)
            (let [retry (k/build e c "retry" [] labels k/build-timeout-ms)]
              (is (= 0 (get-in retry [:run :exit]))
                  (str "retried " occurrence ": status 0: " (get-in retry [:run :stderr])))
              (is (= key (k/key-of (get retry :run) "executed" "chain:other" "compile"))
                  (str "retried " occurrence ": chain:other executed with the key of clean"))
              (is (= "same\n" (get (k/box e ["same-tree" (get clean :out) (get retry :out)]) :stdout))
                  (str "retried " occurrence ": the output is the same tree as that of clean"))
              (k/box e ["remove" (get retry :out)])))
          (k/box e ["remove" trial])))
      (t/log log (str "Failed " (count listings) " directory listings with EIO.")))))
