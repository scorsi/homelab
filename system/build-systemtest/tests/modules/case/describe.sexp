(ns build.case.describe
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [blank? ends-with? includes? join
                                      replace replace-first split split-lines starts-with? trim]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def rules ["c-test" "files" "ocaml-binary" "ocaml-library" "ocaml-test"
            "rust-binary" "rust-library" "rust-staticlib" "rust-test"])
(def limits {:time-ms 60000 :memory-bytes 1073741824 :depth 10000})
(def reference-path "/system/build-engine/docs/build-files.md")

(defn- exact [fact expected observed]
  (when (not= expected observed)
    (throw (error :describe/mismatch
                  (str fact ": expected " (pr-str expected) ", observed " (pr-str observed)) {}))))

(defn- demand [fact condition]
  (when-not condition
    (throw (error :describe/mismatch fact {}))))

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

; The inspector checks the data syntax and canonical key order. Preserve the paths
; and tokens as written, so a list cannot stand for a vector or a symbol for a string.
(defn- data-lines [e path]
  (let [rows (map (fn [line] (split line "\t" 3))
                  (split-lines (get (k/inspector e ["data" path]) :stdout)))]
    (mapv (fn [line] (mapv (fn [[_ path value]] [path value]) line))
          (partition-by first rows))))

(defn- vector-members [entries key]
  (let [prefix (str key "/")
        children (for [[path value] entries :when (starts-with? path prefix)]
                   (let [[position tail] (split (subs path (count prefix)) "/" 2)]
                     [position tail value]))
        groups (partition-by first children)]
    (exact (str key " vector positions")
           (mapv (fn [i] (str "[" i "]")) (range (count groups)))
           (mapv (fn [group] (first (first group))) groups))
    (mapv (fn [group] (mapv (fn [[_ path value]] [path value]) group)) groups)))

(defn- leaves [path value]
  (cond
    (map? value) (mapcat (fn [[key child]] (leaves (str path (when (not= path "") "/") key) child)) value)
    (vector? value) (mapcat (fn [[i child]] (leaves (str path "/[" i "]") child))
                            (map-indexed vector value))
    :else [[path (pr-str value)]]))

(defn- inspector-definitions [e workspace vocabulary]
  (into {}
        (for [[name {:keys [file]}] vocabulary]
          [name (mapv (fn [line] (split line "\t" 3))
                      (split-lines (get (k/inspector e ["definitions" (str workspace "/" file)])
                                        :stdout)))])))

; In the reference, table names, field names and enum values are inline code.
(defn- code-spans [text]
  (vec (keep (fn [[index part]] (when (odd? index) part))
             (map-indexed vector (split text "`" -1)))))

(defn- section [lines heading]
  (take-while (fn [line] (not (or (starts-with? line "## ") (starts-with? line "### "))))
              (rest (drop-while (fn [line] (not= line heading)) lines))))

(defn- cells [line]
  (mapv trim (rest (split line "|" -1))))

(defn- add-row [table key value description]
  (demand (str "duplicate " description " " key " in the reference") (not (contains? table key)))
  (assoc table key value))

(defn- doc-reference [reference]
  (let [lines (split-lines reference)
        vocabulary-lines (section lines "## Vocabulary")
        rule-lines (section lines "### Rules and fields")
        vocab (reduce
                (fn [table line]
                  (let [[name file names] (cells line)]
                    (add-row table (first (code-spans name))
                             {:file (first (code-spans file)) :names (vec (sort (code-spans names)))}
                             "vocabulary namespace")))
                {} (filter (fn [line]
                             (and (starts-with? line "| `build.")
                                  (not (includes? (first (cells line)) "/"))))
                           vocabulary-lines))
        shared (for [line vocabulary-lines
                     :when (or (starts-with? line "| `build.") (starts-with? line "| `(build."))
                     :let [entry (first (code-spans (first (cells line))))]
                     :when (includes? entry "/")]
                 (first (split (if (starts-with? entry "(") (subs entry 1) entry) " " 2)))
        fields (reduce
                 (fn [table line]
                   (let [[names spec] (cells line)
                         own (map (fn [field] (subs field 1))
                                  (filter (fn [entry] (starts-with? entry ":")) (code-spans spec)))
                         inherited (when (starts-with? spec "those of `rust-library`")
                                     (get table "rust-library"))
                         all (vec (sort (concat inherited own)))]
                     (reduce (fn [table rule] (add-row table rule all "rule"))
                             table (code-spans names))))
                 {} (filter (fn [line] (starts-with? line "| `"))
                            (take-while (fn [line] (not (starts-with? line "| Field |"))) rule-lines)))
        values (reduce (fn [table line]
                         (let [[field value] (cells line)]
                           (add-row table (subs (first (code-spans field)) 1) value "field")))
                       {} (filter (fn [line] (starts-with? line "| `:")) rule-lines))]
    (exact "distinct names in the shared-values table" (count shared) (count (into #{} shared)))
    {:vocabulary vocab :shared (into #{} shared) :fields fields :values values}))

; For prose fields the first item is a prefix (nil: no prefix); the remaining
; items must occur in order. The enum tokens themselves are read below.
(def value-shapes
  {"kind" ["Keyword:"] "role" ["String: a leaf name"]
   "edition" ["String:"] "optimize" ["String:"]
   "crate" [nil "[a-z_][a-z0-9_]{0,63}"]
   "flags" ["Sequence of strings without repetition"]
   "features" ["Set of strings:" "[A-Za-z0-9_][A-Za-z0-9_.+-]{0,63}"]
   "cfgs" ["Set of strings" "[A-Za-z_][A-Za-z0-9_]{0,63}" "`_` and `feature` are reserved"]
   "root" ["String: the path"]
   "srcs" [nil "Rust and OCaml: set of paths and glob values" "files" "c-test" "set of paths"]
   "run-srcs" ["Set of paths and glob values"] "archive" ["String: the leaf name"]
   "c-stubs" ["Set of paths and glob values"]
   "c-flags" ["Sequence of strings without repetition" "`c-test`'s `:flags`"]
   "stdlib-libraries" ["Sequence of strings without repetition"]
   "c-link-flags" ["Sequence of strings without repetition"]
   "wrap-symbols" ["Sequence of strings without repetition" "[A-Za-z_][A-Za-z0-9_]{0,254}"]
   "executable" ["Keyword:"] "distribution" ["Keyword:"]
   "links" ["Sequence without repetition"] "output" ["String:" "a single path component"]})

(defn- value-shape [value [prefix & parts]]
  (and (or (nil? prefix) (starts-with? value prefix))
       (loop [tail (subs value (count prefix)) remaining parts]
         (if-let [part (first remaining)]
           (when-let [at (index-of tail part)]
             (recur (subs tail (+ at (count part))) (rest remaining)))
           true))))

(defn- field [name type order text]
  (merge {:name name :type type} (when order {:order order}) (when text {:text text})))

(defn- source-field [name] (field name :sources :set nil))
(defn- sequence-field [name text] (field name :strings :unique-sequence text))
(defn- string-field [name text] (field name :string nil text))
(defn- identifier [first rest max] {:kind :identifier :first first :rest rest :max max})

(defn- enum [text opener]
  {:kind :enum
   :values (vec (for [token (code-spans text)
                     :when (and (starts-with? token opener)
                                (or (= opener ":") (ends-with? token "\"")))]
                  (subs token 1 (if (= opener ":") (count token) (dec (count token))))))})

(defn- schemas [values]
  (let [flags (get values "flags")
        [_ after-rust] (split flags "Rust: " 2)
        [rust-flags after-ocaml] (split after-rust ". OCaml: " 2)
        [ocaml-flags after-ocaml-flags] (split after-ocaml "; " 2)
        [_ c-flags] (split after-ocaml-flags " C: " 2)
        _ (demand "the flags reference must state Rust, OCaml and C values"
                  (every? (fn [part] (not (blank? part))) [rust-flags ocaml-flags c-flags]))
        c-enum (enum c-flags "\"")
        links (field "links" :dependencies :unique-sequence nil)
        c-link (sequence-field "c-link-flags" (enum (get values "c-link-flags") "\""))
        output (string-field "output" {:kind :leaf})
        run-srcs (source-field "run-srcs")
        paths (field "srcs" :strings :set {:kind :path})
        keyword-field (fn [name] (field name :keyword nil (enum (get values name) ":")))
        string-enum (fn [name] (string-field name (enum (get values name) "\"")))
        ocaml [(sequence-field "flags" (enum ocaml-flags "\"")) links (source-field "srcs")
               (sequence-field "stdlib-libraries" (enum (get values "stdlib-libraries") "\""))]
        stubs [(sequence-field "c-flags" c-enum) (source-field "c-stubs")]
        lower "abcdefghijklmnopqrstuvwxyz"
        upper "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        digits "0123456789"
        cfg (str lower upper "_")
        feature (str cfg digits)
        letter (str upper lower "_")
        rust [(field "cfgs" :strings :set
                     (assoc (identifier cfg feature 64) :kind :setting :reserved ["_" "feature"]))
              (string-field "crate" (identifier (str lower "_") (str lower "_" digits) 64))
              (string-enum "edition")
              (field "features" :strings :set (identifier feature (str feature ".+-") 64))
              (sequence-field "flags" (enum rust-flags "\""))
              links (string-enum "optimize") (string-field "root" {:kind :path}) (source-field "srcs")]]
    {"files" [(keyword-field "kind") (string-field "role" {:kind :leaf}) paths]
     "c-test" [c-link (sequence-field "flags" c-enum) links paths]
     "rust-library" rust "rust-staticlib" rust "rust-binary" (conj rust output) "rust-test" (conj rust run-srcs)
     "ocaml-library" (concat ocaml stubs [(string-field "archive" {:kind :leaf})])
     "ocaml-binary" (concat ocaml [c-link output (keyword-field "distribution")])
     "ocaml-test" (concat ocaml stubs [c-link run-srcs (keyword-field "executable")
                                      (sequence-field "wrap-symbols" (identifier letter (str letter digits) 255))])}))

(defn- rules-match [actual fields values]
  (for [name (keys fields)]
    (demand (str "unexpected documented rule " name) (some (fn [rule] (= rule name)) rules)))
  (let [members (mapv (fn [line] (vector-members line ":fields")) actual)]
    (for [[name fields-read] (map vector rules members)]
      (do
        (demand (str "missing documentation for rule " name) (contains? fields name))
        (exact (str name " fields in the reference")
               (mapv pr-str (get fields name))
               (mapv (fn [field] (get (into {} field) ":name")) fields-read))))
    (let [used (into #{} (mapcat val fields))]
      (for [field used]
        (demand (str "missing field description for :" field) (contains? values field)))
      (for [field (keys values)]
        (demand (str "unused field description for :" field) (contains? used field))))
    (exact "field descriptions with shape oracles" (keys value-shapes) (keys values))
    (for [[name shape] value-shapes]
      (demand (str "unexpected value contract for :" name) (value-shape (get values name) shape)))
    (let [schemas-by-rule (schemas values)
          implementations {"c" "c 1" "files" "files 2" "ocaml" "ocaml 2" "rust" "rust 1"}]
      (exact "rules with full schema oracles" rules (vec (keys schemas-by-rule)))
      (for [[name line fields-read] (map vector rules actual members)]
        (let [backend (first (split name "-" 2))
              expected (sort-by (fn [field] (get field :name)) (get schemas-by-rule name))]
          (exact (str name " schema field count") (count expected) (count fields-read))
          (for [[field observed] (map vector expected fields-read)]
            (exact (str name " :" (get field :name) " schema") (vec (leaves "" field)) observed))
          (let [header (filterv (fn [[path _]] (not (starts-with? path ":fields/"))) line)
                metadata (into {} header)]
            (exact (str "the backend of each rule: " name " :implementation, that of its backend")
                   (pr-str (get implementations backend)) (get metadata ":implementation"))
            (exact (str "the backend of each rule: " name " :toolchain, the name of the backend, "
                        "and none for files")
                   (pr-str (when (not= name "files") backend)) (get metadata ":toolchain"))
            (exact (str name " schema keys outside :fields")
                   [":implementation" ":rule" ":toolchain"] (mapv first header))))))))

(defn- arity [name]
  (case name "deftarget" 2 "program-links" 2 "glob" 1
        (when (some (fn [rule] (= name rule)) rules) 1)))

(defn- whitespace? [codepoint]
  (or (<= 9 codepoint 13) (<= 8192 codepoint 8202)
      (contains? #{32 133 160 5760 8232 8233 8239 8287 12288} codepoint)))

(defn- documented? [token]
  (and (string? token) (starts-with? token "\"") (ends-with? token "\"")
       (let [body (subs token 1 (dec (count token)))]
         (loop [i 0]
           (cond
             (= i (count body)) false
             (and (<= (+ i 2) (count body))
                  (contains? #{"\\n" "\\t" "\\r"} (subs body i (+ i 2))))
             (recur (+ i 2))
             (and (<= (+ i 6) (count body))
                  (contains? #{"\\u000b" "\\u000c"} (subs body i (+ i 6))))
             (recur (+ i 6))
             (whitespace? (first (codepoints (subs body i (inc i))))) (recur (inc i))
             :else true)))))

(defn- parameter? [token]
  (and (string? token) (not (blank? token))
       (every? (fn [char] (or (<= 97 char 122) (= char 45))) (codepoints token))))

(defn- definitions-match [actual vocabulary shared sources]
  (demand "no vocabulary tables found" (not (empty? vocabulary)))
  (exact "vocabulary order: the lines after the rules"
         (mapv pr-str (keys vocabulary)) (mapv (fn [line] (get (into {} line) ":namespace")) actual))
  (let [entries
        (for [[[namespace {:keys [file names]}] line] (map vector vocabulary actual)]
          (let [definitions (vector-members line ":definitions")
                tokens (mapv (fn [definition] (get (into {} definition) ":name")) definitions)
                source (get sources namespace)]
            (exact (str namespace " names from Vocabulary") (mapv pr-str names) (vec (sort tokens)))
            (exact (str namespace " definition order") (mapv (fn [[name]] (pr-str name)) source) tokens)
            (for [[[name line column] fields] (map vector source definitions)]
              (let [definition (into {} fields)
                    full-name (str namespace "/" name)
                    args (filterv (fn [[path _]] (or (= path ":arglists") (starts-with? path ":arglists/")))
                                  fields)]
                (exact (str full-name " definition location") [line column]
                       [(get definition ":line") (get definition ":column")])
                (exact (str full-name " source") (pr-str file) (get definition ":source"))
                (exact (str full-name " macro") (pr-str (= name "deftarget")) (get definition ":macro"))
                (demand (str full-name " has no nonblank documentation") (documented? (get definition ":doc")))
                (if-let [n (arity name)]
                  (do
                    (exact (str full-name " arglists: one list of the right count of names")
                           (mapv (fn [i] (str ":arglists/(0)/[" i "]")) (range n))
                           (mapv first args))
                    (demand (str full-name " has malformed arglist names") (every? parameter? (map second args))))
                  (exact (str full-name " is a convention value, not a function") [] args))
                [full-name (arity name)]))))]
    (let [members (mapcat identity entries)
          values (into #{} (for [[name args] members :when (nil? args)] name))
          ; The shared-values table also documents one function, in call notation.
          helper "build.engine/program-links"]
      (exact "names in the shared-values table: those of the description that are no function"
             (disj shared helper) values)
      (exact "names in the shared-values table including program-links"
             shared (into #{helper} values)))))

(defn- judge [description reference sources]
  (try
    (let [native (first description)
          rule-lines (vec (take (count rules) (rest description)))
          vocabulary-lines (drop (inc (count rules)) description)
          {:keys [fields values vocabulary shared]} reference]
      (exact "native interface: the first line"
             (vec (leaves "" {:namespace "build.native"
                              :natives (mapv (fn [name] {:name name :arities [(if (= name "target") 2 1)]})
                                             (sort (concat rules ["glob" "target"])))}))
             native)
      (exact "rule order: the nine lines after the first" (mapv pr-str rules)
             (mapv (fn [line] (get (into {} line) ":rule")) rule-lines))
      (rules-match rule-lines fields values)
      (definitions-match vocabulary-lines vocabulary shared sources)
      nil)
    (catch :describe/mismatch failure (ex-message failure))))

(defn- setup [e]
  (let [c (assoc (k/start-case e "describe") :ws (str (k/root e) "/repo"))]
    (k/write-config-without-toolchains e c (assoc limits :namespaces :workspace))
    c))

(defn- corrupt-build-files [e workspace]
  (k/box e ["write" (str workspace "/toolchains.sexp") "not a catalog\n"])
  (k/box e ["append" (str workspace "/system/build-cli/build.sexp") "]\n" "1"]))

(defn- describe [e c]
  (k/engine e c ["describe" "--config" (get c :config) "--workspace" (get c :ws)]
            operation-timeout-ms))

(defn- description [e c context]
  (let [run (describe e c)]
    (is (= 0 (get run :exit)) (str context ": status 0: " (get run :stderr)))
    (is (string? (get run :stdout)) (str context ": standard output is text"))
    (get run :stdout)))

(defn- inspect-description [e c tag output]
  (let [path (str (get c :dir) "/" tag ".data")]
    (k/box e ["write" path output])
    (data-lines e path)))

(defn- inputs [e c]
  (let [ws (get c :ws)
        _ (corrupt-build-files e ws)
        output (description e c "it evaluates no body of a build file and reads no catalog")
        doc (text e c (str ws reference-path))
        reference (doc-reference doc)]
    {:output output :doc doc :reference reference
     :data (inspect-description e c "original" output)
     :sources (inspector-definitions e ws (get reference :vocabulary))}))

(deftest reference [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "reference"
      (let [{:keys [data reference sources]} (inputs e (setup e))
            finding (judge data reference sources)]
        (is (nil? finding)
            (str "reference: the native interface, rule order, fields, schemas, vocabulary, "
                 "definitions and shared values agree with the reference and the sources: " finding))))))

(defn- change-lines [text f]
  (str (join "\n" (keep f (split-lines text))) "\n"))

(defn- change-line [text data field name f]
  (str (join "\n"
             (map (fn [line entries]
                    (let [fields (into {} entries)]
                      (if (= (pr-str name) (get fields field)) (f line fields) line)))
                  (split-lines text) data))
       "\n"))

(defn- swap-c-definitions [output data]
  (change-line output data ":namespace" "build.c"
    (fn [line _]
      ; c-test has :arglists first, while strict-flags has :column first.
      (let [[prefix definition-list] (split line ":definitions [" 2)
            [definitions namespace] (split definition-list "] :namespace " 2)
            [first-definition second-definition] (split definitions "} {:column " 2)]
        (is (and second-definition namespace)
            "checker: the two build.c definitions can be swapped")
        (str prefix ":definitions [{:column " second-definition " " first-definition
              "}] :namespace " namespace)))))

(defn- blank-c-documentation [output data]
  (change-line output data ":namespace" "build.c"
    (fn [line fields]
      (let [doc (get fields ":definitions/[1]/:doc")]
        (is (and (= "\"strict-flags\"" (get fields ":definitions/[1]/:name")) (string? doc))
            "checker: the :doc of one definition made of spaces alone: build.c/strict-flags")
        (replace-first line (str ":doc " doc " :line ") ":doc \"   \" :line ")))))

(defn- move-definition-places [output]
  (let [[before & locations] (split output " :line " -1)]
    (str before
         (apply str (for [tail locations]
                      (let [[_ after] (split tail " " 2)]
                        (str " :line 999999 " after)))))))

(defn- mutate-doc-row [doc row update]
  (change-lines doc (fn [line] (if (starts-with? line (str "| `" row "` |")) (update line) line))))

(defn- expect-finding [log name expected data reference sources]
  (step log name
    (let [finding (judge data reference sources)]
      (is (and (string? finding) (starts-with? finding expected))
          (str "checker: " name " names " expected "; observed " finding))
      (t/log log finding))))

(deftest checker [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (setup e)
          {:keys [output doc data reference sources]} (inputs e c)
          finding (judge data reference sources)]
      (is (nil? finding) (str "checker: on the inputs as they are it finds nothing: " finding))
      (for [[name expected changed]
            [["arity list on the first line" "native interface:" (replace-first output ":arities [1]" ":arities (1)")]
              ["two definitions of build.c swapped" "build.c definition order:" (swap-c-definitions output data)]
              ["distribution type" "ocaml-binary :distribution schema:"
               (change-line output data ":rule" "ocaml-binary"
                 (fn [line _] (replace-first line ":type :keyword" ":type :string")))]
              ["every definition line" "build.c/c-test definition location:" (move-definition-places output)]
              ["the :doc of one definition made of spaces alone"
               "build.c/strict-flags has no nonblank documentation" (blank-c-documentation output data)]]]
        (let [tag (str "description-" (replace name " " "-"))]
          (is (not= output changed) (str "checker: " name " changes the description"))
          (expect-finding log name expected (inspect-description e c tag changed) reference sources)))
      (for [[name expected changed]
            [["rule c-library added" "unexpected documented rule c-library"
              (mutate-doc-row doc "c-test" (fn [line] (str line "\n| `c-library` | `:srcs` |")))]
             ["field :other1 added" "ocaml-binary fields in the reference:"
              (mutate-doc-row doc "ocaml-binary" (fn [line] (str (subs line 0 (dec (count line))) "`:other1` |")))]
             ["2025 for 2024 in edition" "rust-binary :edition schema:"
              (mutate-doc-row doc ":edition" (fn [line] (replace-first line "\"2024\"" "\"2025\"")))]
             ["description of distribution removed" "missing field description for :distribution"
              (mutate-doc-row doc ":distribution" (fn [_] nil))]]]
        (do
          (is (not= doc changed) (str "checker: " name " changes the reference"))
          (expect-finding log name expected data (doc-reference changed) sources))))))

(deftest relocated [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [{:keys [dir ws] :as c} (setup e)
          moved (str dir "/relocated checkout")
          empty (str dir "/empty")]
      (corrupt-build-files e ws)
      (let [original (description e c "relocated control")]
        (is (not= "" original) "relocated: the reference description is not empty")
        (step log "path with a space"
          (k/box e ["copy" ws moved])
          (is (= original (description e (assoc c :ws moved) "path with a space"))
              "relocated: the same bytes are printed for a copy of repo/ at a path with a space"))
        (step log "empty workspace"
          (let [external (assoc c :ws empty :config (str dir "/external.config"))]
            (k/box e ["mkdir" empty])
            (k/write-config-without-toolchains e external (assoc limits :namespaces :fixture))
            (is (= original (description e external "empty workspace"))
                "relocated: the same bytes are printed for an empty workspace with :namespaces :fixture")))))))

(defn- refused [e c context expected]
  (let [run (describe e c)]
    (is (= 1 (get run :exit)) (str context ": status 1: " (get run :stderr)))
    (is (= "" (get run :stdout)) (str context ": empty standard output"))
    (is (= expected (get run :stderr))
        (str context ": standard error is " (pr-str expected) "; observed " (pr-str (get run :stderr))))))

(deftest refusals [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [{:keys [ws] :as c} (setup e)
          module (str ws "/system/build-engine/modules/zzz.sexp")
          evaluating (str "\n  evaluating " module "\n")]
      (step log "require build"
        (k/box e ["write" module "(ns build.zzz\n  (:require [build]))\n"])
        (refused e c "(:require [build])"
                 (str "error evaluation-load " module
                      ":2:13: namespace build cannot be found: a namespace is PRODUCT.NAME" evaluating)))
      (for [[metadata column] [[":doc" 26] [":arglists" 31]]]
        (step log metadata
          (k/box e ["write" module (str "(ns build.zzz)\n(def ^{" metadata " (fn [] nil)} broken 0)\n")])
          (refused e c (str "non-data " metadata)
                   (str "error evaluation-invalid " module ":2:" column ": broken: " metadata
                        " must be data" evaluating))))
      ; Missing limits must be reported before the remaining invalid module is read.
      (for [limit [:time-ms :memory-bytes :depth]]
        (step log (str "without " limit)
          (k/write-config-without-toolchains e c (assoc limits :namespaces :workspace limit nil))
          (refused e c (str "a configuration without " limit)
                   "error evaluation-limit-missing configuration requires every evaluation limit\n"))))))
