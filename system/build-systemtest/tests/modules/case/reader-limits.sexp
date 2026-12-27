(ns build.case.reader-limits
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first split starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def data-limit 67108864)
(def foreign-size 268435456)
(def summary-v1 "48424c440601")
; Fourteen bytes: six of header and two four-byte empty-list counts.
(def empty-summary (str summary-v1 "0000000000000000"))
(def foreign-prefix "48424c44060200000000")
(def foreign-report "reason summary-format 2 1\n")
(def sizes [["small" 2] ["bulk" 1600000]])

(defn- u32 [number]
  (let [digits "0123456789abcdef"]
    (loop [left number remaining 4 encoded ""]
      (if (= remaining 0)
        encoded
        (let [byte (rem left 256)
              high (quot byte 16)
              low (rem byte 16)]
          (recur (quot left 256) (dec remaining)
                 (str encoded (subs digits high (inc high)) (subs digits low (inc low)))))))))

(defn- fixtures [e dir]
  (let [p "0100000070"]
    (k/box e ["write-bytes" (str dir "/current.summary") empty-summary])
    (k/box e ["write-bytes" (str dir "/foreign.summary") foreign-prefix])
    (k/box e ["resize" (str dir "/foreign.summary") (str foreign-size)])
    (for [[size n] sizes]
      (let [summary (str dir "/" size ".summary")
            bundle (str dir "/" size ".bundle")
            declaration-header (str "48424c440104" p p "00000000" (u32 n))
            first-export "070000006d697373696e6702"
            set-length (+ (quot (count (str declaration-header first-export)) 2)
                          (* 5 (dec n)))]
        ; One project named p in product p, N empty target names, no target entries.
        (k/box e ["write-bytes" summary (str summary-v1 "01000000" p p (u32 n))])
        (k/box e ["append-bytes" summary "00000000" (str n)])
        (k/box e ["append-bytes" summary "00000000" "1"])
        ; One declaration set at foundation/p, with no targets and N public exports.
        (k/box e ["write-bytes" bundle
                  (str "48424c440204010000000c000000666f756e646174696f6e2f70"
                       (u32 set-length) declaration-header first-export)])
        (k/box e ["append-bytes" bundle "0000000002" (str (dec n))])))))

(defn- affected [base head]
  ["affected" "--base-summary" base "--head-summary" head])

(defn- limited-command [name arguments]
  (into ["run" name operation-timeout-ms "--" "built/hlab-build"] arguments))

(defn- result-summary [dir size]
  (str dir "/" size "-result.summary"))

(defn- counts [e {:keys [dir ws config]} current]
  (let [commands
        (mapcat (fn [[size _]]
                  [(limited-command (str dir "/" size "-summary")
                                    (affected current (str dir "/" size ".summary")))
                   (limited-command (str dir "/" size "-bundle")
                                    ["summarize" "--config" config "--workspace" ws
                                     "--declarations" (str dir "/" size ".bundle")
                                     "--emit" (result-summary dir size)])])
                sizes)]
    (k/together e (into [["limit-data" data-limit]] commands) (+ (* 4 operation-timeout-ms) 1000))
    (for [kind ["summary" "bundle"]]
      (let [small (k/program e (str dir "/small-" kind))
            bulk (k/program e (str dir "/bulk-" kind))
            stderr (get bulk :stderr)
            bulk-error (str "error graph " dir "/bulk." kind ": ")
            small-error (str "error graph " dir "/small." kind ": ")]
        (is (= 1 (get bulk :exit)) (str "counts " kind ": for bulk, status 1: " stderr))
        (is (and (string? stderr) (starts-with? stderr bulk-error))
            (str "counts " kind ": standard error holds " bulk-error stderr))
        (is (= (get small :stderr) (replace-first stderr bulk-error small-error))
            (str "counts " kind ": standard error is what small printed with the name changed; "
                 "a count is refused before a list of its length is made"))
        (is (= "" (get bulk :stdout)) (str "counts " kind ": standard output is empty"))))
    (is (not (k/present? e (result-summary dir "bulk"))) "counts: no summary is emitted")))

(defn- foreign-reads [lines path]
  (let [descriptor (str "<" (pr-str path) "> ")
        fields (mapv (fn [line] (split line " " 5)) lines)
        returns (into {} (for [[kind place index status value] fields :when (= kind "exit")]
                           [[place index] [status value]]))
        reads (filterv (fn [[kind place _ call]] (= ["enter" "0" "read"] [kind place call]))
                       fields)]
    (vec
      (for [i (range (count reads))
            :let [[_ place index _ args] (nth reads i)]
            :when (let [[fd arguments] (split args "<" 2)]
                    (and (some? (parse-number fd)) arguments
                         (starts-with? (str "<" arguments) descriptor)))]
        [(inc i) index (get returns [place index])]))))

(defn- check-foreign [run context]
  (is (= 0 (get run :exit)) (str context ": status 0: " (get run :stderr)))
  (is (= foreign-report (get run :stdout))
      (str context ": standard output is reason summary-format 2 1; "
           "a summary of another version is read to its header")))

(deftest reader-limits [case-traced log]
  (t/with-environment [e case-traced {} operation-timeout-ms]
    (let [c (k/start-case e "reader-limits")
          dir (get c :dir)
          current (str dir "/current.summary")
          foreign (str dir "/foreign.summary")
          arguments (affected foreign current)
          trace-arguments (into ["built/hlab-build"] arguments)]
      (k/write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                           :namespaces :fixture :toolchain-root (get c :toolchain)})
      (fixtures e dir)
      (step log "counts" (counts e c current))
      (step log "foreign"
        (let [name (str dir "/foreign")]
          (k/together e [["limit-data" data-limit] (limited-command name arguments)]
                      (+ operation-timeout-ms 1000))
          (check-foreign (k/program e name) "foreign")))
      (let [occurrence
            (step log "prefix"
              (let [{:keys [run lines]} (k/traced e c "prefix" ["read"] [] trace-arguments
                                                 operation-timeout-ms)
                    reads (foreign-reads lines foreign)
                    lengths (mapv (fn [[_ _ [status value]]]
                                    (when (= status "ok") (parse-number value)))
                                  reads)]
                (check-foreign run "prefix")
                (is (and (every? (fn [length] (and (some? length) (<= 0 length))) lengths)
                         (= 10 (reduce + 0 lengths)))
                    (str "prefix: the reads of foreign.summary return ten bytes in all: " reads))
                (first (first reads))))]
        ; The prefix check already bounds reads to ten bytes. Fail only the first read.
        (step log "fault"
          (let [rule (str "0:read:" occurrence ":error=EIO")
                {:keys [run lines]} (k/traced e c "fault" ["read"] [rule] trace-arguments
                                             operation-timeout-ms)
                [target index returned] (first (foreign-reads lines foreign))
                stderr (get run :stderr)]
            (is (and (= occurrence target) (= ["error" "EIO"] returned)
                     (= [(str "rule 0 " index " " rule)]
                        (filterv (fn [line] (starts-with? line "rule ")) lines)))
                (str "fault: the rule was applied on the first read of foreign.summary: " rule))
            (is (= 1 (get run :exit)) (str "fault: status 1: " stderr))
            (is (and (string? stderr) (starts-with? stderr (str "error graph " foreign ": ")))
                (str "fault: standard error holds error graph " foreign ": " stderr))))))))
