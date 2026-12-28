(ns build.case.handoff
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? join last-index-of split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def build-ms 600000)
(def build-product ["--product" "build"])
(def store-labels
  ["content-addressed-store:archive" "content-addressed-store:caller" "content-addressed-store:header"
   "content-addressed-store:lib" "content-addressed-store:test" "content-addressed-store:ocaml-binding"
   "content-addressed-store:ocaml-binding-test" "content-addressed-store-testkit:ownership"
   "content-addressed-store-testkit:tool"])
(def engine-path "/build-cli/hlab-build")
(def store-test-stdout "content-addressed-store/test/stdout")
(def fixtures "repo/system/build-systemtest/fixtures/handoff/")
(def stub-labels ["build-engine:boundary" "build-engine:library" "content-addressed-store:ocaml-binding"])

(def first-row "first: a new store is all executions")
(def second-row "second: the actions of its report are those of first")
(def warm-row "warm: what is restored from a store is what was stored")
(def no-export-row "no-export: a source that is exported is no action, and asking for it publishes nothing")
(def whole-store-row "whole-store: the nine labels are the whole product")

(def edits
  [{:name "test-source" :path "foundation/content-addressed-store/tests/unit.rs"
    :replace ["let expected = hash(&data);" "let expected = std::hint::black_box(hash(&data));"]
    :counts [2 1]}
   {:name "manifest-comment" :path "system/build-rules-c/build.sexp"
    :append "\n; Handoff replay: no declaration changes.\n"
    :counts [0 0]}
   {:name "interface" :path "system/build-engine/src/files_rules.mli"
    :append "\nval schemas : Declaration.schema list\n"
    :counts [24 9]}
   {:name "header-comment" :path "foundation/content-addressed-store/include/hlab-cas.h"
    :append "\n/* Handoff replay: unchanged C semantics. */\n"
    :test-product true :counts [4 21]}
   {:name "header-semantic" :path "foundation/content-addressed-store/include/hlab-cas.h"
    :replace ["#define HLAB_CAS_ABI_VERSION 5u\n"
              "#define HLAB_CAS_ABI_VERSION ((const volatile uint32_t){5u})\n"]
    :test-product true :counts [17 21]}
   {:name "rust-test-convention" :path "system/build-rules-rust/modules/rust.sexp"
    :replace ["(assoc crate-fields :optimize \"0\" :flags [])"
              "(assoc crate-fields :optimize \"1\" :flags [])"]
    :counts [4 3 1]}
   {:name "ocaml-library-convention" :path "system/build-rules-ocaml/modules/ocaml.sexp"
    :replace ["  {:srcs src-modules\n   :flags compile-flags"
              "  {:srcs src-modules\n   :flags [\"-g\"]"]
    :test-product true :counts [100 34 12]}])

(defn- file-text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- text-of [lines]
  (apply str (map (fn [line] (str line "\n")) lines)))

(defn- success [run row]
  (is (= 0 (get run :exit)) (str row ": status 0: " (get run :stderr))))

(defn- engine-success [e engine arguments row]
  (let [run (t/run e (assoc t/plain-fields :arguments (into [engine] arguments)) operation-timeout-ms)]
    (success run row)
    run))

(defn- read-report [run]
  (let [text (get run :stdout)
        _ (is (string? text) "the build report is available as text")
        lines (mapv (fn [line] (split line " " 5)) (split-lines text))
        of-verb (fn [verb]
                  (vec (sort (for [[word label action key] lines :when (= word verb)]
                               [label action key]))))
        executed (of-verb "executed")
        hits (of-verb "hit")]
    {:executed executed
     :hits hits
     :actions (vec (sort (map (fn [[label action _]] [label action]) (concat executed hits))))}))

(defn- build [e c engine tag options labels row]
  (k/with-row row
    (fn []
      (let [built (k/build-by e c engine tag options labels build-ms (fn [run] (success run row)))]
        (assoc built :report (read-report (get built :run)))))))

(defn- tree-differences [e a b]
  (let [text (get (k/box e ["same-tree" a b]) :stdout)]
    (if (= "same\n" text)
      []
      (mapv (fn [line] (split line ": " 2)) (split-lines text)))))

(defn- in-engine-dir [built]
  (str (get built :out) engine-path))

(defn- check-distribution [e built row]
  (let [dir (in-engine-dir built)
        [[_ root-kind] & entries] (k/listing e [dir])
        names (mapv (fn [[path _]] (subs path (inc (count dir)))) entries)]
    (is (= "directory" root-kind) row)
    (is (= ["hlab-build" "hlab-build-real" "ld-linux-x86-64.so.2" "libc.so.6" "libm.so.6"] names) row)
    (is (every? (fn [[_ kind]] (= "file" (first (split kind " " 3)))) entries) row)))

(defn- all-executed [report row]
  (is (seq (get report :executed)) (str row ": the report has an executed line"))
  (is (empty? (get report :hits)) (str row ": the report has no hit line")))

(defn- log-launches [log tag built]
  (t/log log (str tag ": " (get built :launches) " observed launches, "
                  (- (count (get built :requests)) (k/requests-of-kind built "test-run"))
                  " requests other than test-run")))

(def digits (into #{} (codepoints "0123456789")))

(defn- decimal-digits? [text]
  (and (string? text) (not= "" text)
       (every? (fn [code] (contains? digits code)) (codepoints text))))

(defn- duration? [text]
  (and (ends-with? text "s")
       (let [[whole fraction extra] (split (subs text 0 (dec (count text))) "." 3)]
         (and (nil? extra) (decimal-digits? whole) (decimal-digits? fraction)))))

(defn- test-result-lines [lines]
  (filterv (fn [line] (starts-with? line "test result: ok. ")) lines))

(defn- without-duration [text row]
  (let [lines (split text "\n" -1)
        summaries (test-result-lines lines)]
    (is (= 1 (count summaries)) (str row ": one test result: ok. line"))
    (let [summary (first summaries)
          [front duration extra] (split summary "; finished in " 3)]
      (is (and (some? duration) (nil? extra) (duration? duration))
          (str row ": the test result ends with a duration"))
      (mapv (fn [line] (if (= line summary) (str front "; finished in ") line)) lines))))

(defn- test-stdout-difference [left right row]
  (let [a (without-duration left row)
        b (without-duration right row)]
    (some (fn [i] (when (not= (nth a i nil) (nth b i nil)) (inc i)))
          (range (max (count a) (count b))))))

(defn- check-agreement [e c first second]
  (let [row "agree: the two files differ by a duration alone"]
    (k/with-row row
      (fn []
        (let [a (get first :out)
              b (get second :out)
              differences (tree-differences e a b)]
          (when (seq differences)
            (is (= [["differ" store-test-stdout]] differences)
                (str row ": the only different file is the store test's stdout"))
            (is (nil? (test-stdout-difference (file-text e c (str a "/" store-test-stdout))
                                             (file-text e c (str b "/" store-test-stdout)) row))
                row)))))))

(defn- generation-control [e c first]
  (let [row "control: neither judge takes what differs"]
    (k/with-row row
      (fn []
        (let [out (get first :out)
              original (str out "/" store-test-stdout)
              copy (str (get c :dir) "/changed-test.stdout")
              text (file-text e c original)
              lines (split text "\n" -1)
              test-line (some (fn [[i line]]
                                (let [[word name tail] (split line " " 3)]
                                  (when (and (= word "test") (some? tail) (starts-with? tail "... "))
                                    [i name tail])))
                              (map-indexed vector lines))]
          (is (seq (tree-differences e (str out "/build-cli") (str out "/build-engine")))
              (str row ": same-tree does not print same"))
          (is (some? test-line) (str row ": the store test names a test"))
          (let [[i name tail] test-line]
            (k/box e ["write" copy (join "\n" (assoc lines i (str "test " name "_handoff_control " tail)))])
            (is (= (inc i) (test-stdout-difference text (file-text e c copy) row))
                (str row ": the comparison names the line of the test"))))))))

(defn- store-case [c store index]
  (assoc c :store (str (get c :dir) "/" store) :index (str (get c :dir) "/" index)))

(defn- generations [e c log second-case]
  (let [first (step log "first"
                (let [first-case (store-case c "s1" "i1")
                      _ (k/with-row first-row (fn [] (k/create-store e first-case)))
                      built (build e first-case "built/hlab-build" "g1" build-product store-labels first-row)
                      row "first: a test of the repository was run"]
                  (all-executed (get built :report) first-row)
                  (k/with-row row
                    (fn []
                      (let [text (file-text e c (str (get built :out) "/" store-test-stdout))]
                        (is (= 1 (count (test-result-lines (split-lines text)))) row))))
                  (log-launches log "first" built)
                  built))
        g2 (str (in-engine-dir first) "/hlab-build")]
    (step log "distribution"
      (let [row "distribution: five files and nothing else"]
        (k/with-row row (fn [] (check-distribution e first row)))))
    (step log "seed"
      (let [row "seed: the engine that an engine built is, byte for byte, the engine that built it"]
        (k/with-row row
          (fn []
            (let [seed (str (k/root e) "/built")]
              (is (= [] (tree-differences e (in-engine-dir first) seed)) row))))))
    (let [second (step log "second"
                   (k/with-row second-row
                     (fn []
                       (let [[[_ kind]] (k/listing e [g2])]
                         (is (= ["file" "executable"] (vec (take 2 (split kind " " 3))))
                             "second: G2 is an executable file"))
                       (k/create-store e second-case)
                       (let [built (build e second-case g2 "g2" build-product store-labels second-row)
                             report (get built :report)]
                         (all-executed report second-row)
                         (is (= (get-in first [:report :actions]) (get report :actions)) second-row)
                         (log-launches log "second" built)
                         (t/log log (str "Generation keys equal: "
                                         (= (get-in first [:report :executed]) (get report :executed))))
                         built))))]
      (step log "agree" (check-agreement e c first second))
      (step log "control" (generation-control e c first))
      {:engine g2 :second second})))

(defn- directory-modes [e roots]
  (let [directories (into #{} (for [[path kind] (k/listing e roots) :when (= "directory" kind)] path))
        lines (split-lines (get (k/box e (into ["modes"] roots)) :stdout))
        modes (into {}
                    (for [line lines
                          :let [space (last-index-of line " ")
                                path (subs line 0 space)]
                          :when (contains? directories path)]
                      [path (subs line (inc space))]))]
    (is (every? (fn [root] (contains? directories root)) roots) "both store directory trees exist")
    (is (= directories (into #{} (keys modes))) "the modes of every directory are available")
    modes))

(def without-write [0 1 0 1 4 5 4 5])

(defn- readonly-mode [mode]
  (str (subs mode 0 1)
       (apply str (map (fn [digit] (nth without-write (- digit 48))) (rest (codepoints mode))))))

(defn- set-modes [e modes mode-of]
  (k/together e (mapv (fn [[path mode]] ["mode" (mode-of mode) path]) modes) operation-timeout-ms))

(defn- warm-store [e c log engine second]
  (let [store (get c :store)
        modes (k/with-row warm-row (fn [] (directory-modes e [(str store "/objects") (str store "/tmp")])))]
    (try
      (let [warm (step log "warm"
                   (k/with-row warm-row
                     (fn []
                       (set-modes e modes readonly-mode)
                       (let [warm (build e c engine "warm" build-product store-labels warm-row)
                             report (get warm :report)]
                         (is (empty? (get warm :requests)) (str warm-row ": no request"))
                         (is (empty? (get report :executed)) (str warm-row ": no executed line"))
                         (is (= (get-in second [:report :executed]) (get report :hits))
                             (str warm-row ": each hit is of second, and they are as many"))
                         (is (= [] (tree-differences e (get second :out) (get warm :out))) warm-row)
                         warm))))]
        (step log "no-export"
          (let [labels (filterv (fn [label] (not= "content-addressed-store:header" label)) store-labels)
                built (build e c engine "no-export" build-product labels no-export-row)]
            (is (empty? (get built :requests)) (str no-export-row ": no request"))
            (is (= (get-in warm [:report :actions]) (get-in built [:report :actions])) no-export-row)))
        (step log "whole-store"
          (k/with-row whole-store-row
            (fn []
              (let [built (build e c engine "store" ["--product" "content-addressed-store"] [] whole-store-row)]
                (is (empty? (get built :requests)) (str whole-store-row ": no request"))
                (for [project ["content-addressed-store" "content-addressed-store-testkit"]]
                  (is (= [] (tree-differences e (str (get second :out) "/" project)
                                             (str (get built :out) "/" project)))
                       (str whole-store-row ": " project))))))))
      (finally (k/with-row whole-store-row (fn [] (set-modes e modes identity)))))))

(defn- action-keys [records]
  (into {} (map (fn [[label action key]] [[label action] key]) records)))

(defn- stub-references [e c built row]
  (k/with-row row
    (fn []
      (let [keys (action-keys (concat (get-in built [:report :executed]) (get-in built [:report :hits])))]
        (into {}
              (for [label stub-labels]
                (let [key (get keys [label "stub-0"])
                      _ (is (some? key) (str row ": " label " has a stub-0 key"))
                      run (k/inspector e ["index-entry" (k/entry-path c key)])
                      lines (split-lines (get run :stdout))
                      [verb name mode reference] (split (nth lines 1 "") " " 4)]
                  (is (= 3 (count lines)) (str row ": " label " has one output"))
                  (is (= ["key" key] (split (first lines) " " 2))
                      (str row ": " label " has the reported key"))
                  (is (= "output" verb) (str row ": " label " has an output"))
                  (is (and (starts-with? name "c-stub-") (ends-with? name ".o"))
                      (str row ": " label " has a C stub object"))
                  (is (= "plain" mode) (str row ": " label " has a plain output"))
                  (is (some? reference) (str row ": " label " has a reference"))
                  [label reference])))))))

(defn- list-file [e name suffix size row]
  (let [text (t/read-file e (str fixtures name "." suffix) operation-timeout-ms)
        lines (split text "\n" -1)]
    (is (= "" (peek lines)) (str row ": the list ends at a line boundary"))
    (let [entries (pop lines)]
      (is (= size (count entries)) (str row ": " name "." suffix " has " size " lines"))
      entries)))

(defn- edit-lists [e edit]
  (let [name (get edit :name)
        [executed affected declared] (get edit :counts)
        row (fn [step] (str step " " name ": the counts of the table are asserted"))]
    (into {}
          (for [[step suffix size] [["built" "executed" executed] ["affected" "affected" affected]
                                    ["declared" "declared" declared]]
                :when (some? size)
                :let [row-text (row step)]]
            [suffix (k/with-row row-text (fn [] (list-file e name suffix size row-text)))]))))

(defn- edit-source [e base edit workspace lists row]
  (let [relative (get edit :path)
        from (str (get base :ws) "/" relative)
        to (str workspace "/" relative)
        text (file-text e base from)
        replacement (get edit :replace)
        changed (if (some? replacement)
                  (let [[needle new] replacement
                        parts (split text needle -1)]
                    (is (= 2 (count parts)) (str row ": the text to replace is there once"))
                    (str (first parts) new (second parts)))
                  (str text (get edit :append)))]
    (k/box e ["write" to changed])
    (is (not (k/same-bytes? e from to)) row)
    (when (contains? lists "declared")
      (let [mirror (str "/system/build-engine/tests/repository-inputs/" relative)
            copied (str workspace mirror)]
        (k/box e ["write" copied changed])
        (is (not (k/same-bytes? e (str (get base :ws) mirror) copied)) row)
        (is (k/same-bytes? e to copied) (str row ": the repository input has the same bytes"))))))

(defn- test-product-lines [summary]
  (vec (sort (for [{:keys [name product targets]} (get summary :projects)
                   :when (and (= "test" product) (not= "test-testkit" name))
                   target targets]
               (str "affected " name ":" target)))))

(defn- summarize [e c engine workspace path row]
  (engine-success e engine ["summarize" "--config" (get c :config) "--workspace" workspace "--emit" path] row))

(defn- check-affected [e c engine baseline head summary lines row]
  (let [path (get baseline :path)]
    (summarize e c engine head summary row)
    (let [workspace (engine-success e engine ["affected" "--config" (get c :config)
                                               "--base" (get c :ws) "--head" head] row)
          compared (engine-success e engine ["affected" "--base-summary" path "--head-summary" summary] row)
          expected (text-of lines)
          actual (get workspace :stdout)]
      (is (= expected actual (get compared :stdout)) row)
      actual)))

(defn- execution-lines [built]
  (mapv (fn [[label action _]] (str label " " action)) (get-in built [:report :executed])))

(defn- check-edited-build [e c engine name lists baseline]
  (let [row (str "built " name)
        built (build e c engine name build-product store-labels row)
        report (get built :report)
        baseline-keys (get baseline :keys)]
    (is (= (get lists "executed") (execution-lines built))
        (str row ": its executions are the lines of F/EDIT.executed"))
    (is (= (get-in baseline [:second :report :actions]) (get report :actions))
        (str row ": its actions are those of second"))
    (for [[label action key] (get report :hits)]
      (is (and (some? key) (= (get baseline-keys [label action]) key))
          (str row ": each hit has the key that second executed for that label and that action: "
               label " " action)))
    built))

(defn- extra-edit-checks [e c name baseline built affected lists]
  (let [out (get built :out)
        old-out (get-in baseline [:second :out])
        old-stubs (get baseline :stubs)]
    (case name
      "manifest-comment"
      (let [row "manifest-comment: a comment in a build file executes nothing and affects nothing"]
        (is (= [] (get lists "executed") (get lists "affected") (execution-lines built)) row)
        (is (= "" affected) row))
      "interface"
      (let [row "interface: files_rules.cmi has other bytes than its file of g2.out"
            file "/build-engine/library/files_rules.cmi"]
        (k/with-row row (fn [] (is (not (k/same-bytes? e (str out file) (str old-out file))) row))))
      "header-comment"
      (let [row "header-comment: a comment compiles the stubs again and stops there"]
        (is (= old-stubs (stub-references e c built row)) (str row ": the three stubs have the references of second"))
        (k/with-row row
          (fn []
            (is (= [["differ" "content-addressed-store/header/hlab-cas.h"]] (tree-differences e old-out out))
                row))))
      "header-semantic"
      (let [row "header-semantic: the stub of content-addressed-store:ocaml-binding has another reference"
            new-stubs (stub-references e c built row)]
        (is (not= (get old-stubs "content-addressed-store:ocaml-binding")
                  (get new-stubs "content-addressed-store:ocaml-binding")) row)
        (for [label ["build-engine:boundary" "build-engine:library"]]
          (is (= (get old-stubs label) (get new-stubs label))
              (str row ": " label " has its reference of second"))))
      nil)))

(defn- run-edit [e c log engine baseline edit]
  (let [name (get edit :name)
        dir (str (get c :dir) "/" name)
        ws (str dir "/ws")
        index (str dir "/index")
        head (assoc c :ws ws :index index)
        summary (str (get c :dir) "/" name ".summary")
        lists (edit-lists e edit)
        affected-lines (get lists "affected")
        expected (if (get edit :test-product)
                   (sort (concat affected-lines (get baseline :test-product)))
                   affected-lines)]
    (step log name
      (step log "changed"
        (let [row (str "changed " name ": the file is other bytes than its file of repo/: the edit took")]
          (k/with-row row
            (fn []
              (k/box e ["mkdir" dir])
              (k/box e ["copy" (get c :ws) ws])
              (k/box e ["copy" (get c :index) index])
              (edit-source e c edit ws lists row)))))
      (let [affected (step log "affected"
                       (let [row (str "affected " name ": the two reports are the same text, which is the list of the edit")]
                         (k/with-row row (fn [] (check-affected e c engine baseline ws summary expected row)))))]
        (when (contains? lists "declared")
          (step log "declared"
            (let [row (str "declared " name ": the labels of F/EDIT.declared")]
              (k/with-row row
                (fn []
                  (let [declared (k/declared (get baseline :summary) (k/summary e summary))]
                    (is (= (get lists "declared") (mapv (fn [label] (str "declared " label)) declared))
                        row)))))))
        (step log "built"
          (let [built (check-edited-build e head engine name lists baseline)]
            (extra-edit-checks e head name baseline built affected lists)
            {:executions (execution-lines built) :affected affected :lists lists}))))))

(defn- check-test-product [e summary]
  (let [row "test-product: the targets of the product test are the lines of F/test-product.targets"]
    (k/with-row row
      (fn []
        (is (= (text-of (list-file e "test-product" "targets" 36 row))
               (text-of (sort (for [{:keys [name product targets]} (get summary :projects)
                                    :when (= "test" product)
                                    target targets
                                    :let [label (str name ":" target)
                                          rule (second (split (first (get-in summary [:targets label :declaration])) "\""))]]
                                (str label " " rule)))))
            row)))))

(defn- check-edits [e c log engine second]
  (let [path (str (get c :dir) "/base.summary")
        row "affected: BASE is the summary of repo/ by G2, status 0"
        baseline (step log "base-summary"
                   (k/with-row row
                     (fn []
                       (summarize e c engine (get c :ws) path row)
                       (let [summary (k/summary e path)]
                         {:path path :summary summary :second second
                          :keys (action-keys (get-in second [:report :executed]))
                          :stubs (stub-references e c second "second: the three stubs have references")
                          :test-product (test-product-lines summary)}))))
        _ (step log "test-product" (check-test-product e (get baseline :summary)))
        outcomes (into {} (for [edit edits] [(get edit :name) (run-edit e c log engine baseline edit)]))]
    (step log "control"
      (let [source (get outcomes "test-source")
            empty-lists (get-in outcomes ["manifest-comment" :lists])]
        (is (not= (get empty-lists "executed") (get source :executions))
            "control: the comparison of built says that the lists differ")
        (is (not= (text-of (get empty-lists "affected")) (get source :affected))
            "control: the comparison of affected says that the lists differ")))))

(deftest handoff [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row first-row
              (fn []
                (let [c (k/pinned-toolchains e (k/start-case e "handoff") ["rust" "c" "ocaml"])]
                  (k/observe-arguments e c ["work/ocaml/store_stubs.c" "work/src/platform_stubs.c"
                                            "work/tests/ownership.c"])
                  c)))
          second-case (store-case c "s2" "i2")
          {:keys [engine second]} (step log "generations" (generations e c log second-case))]
      (step log "warm-store" (warm-store e second-case log engine second))
      (step log "edits" (check-edits e second-case log engine second)))))
