(ns build.case.summarize
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def limits {:time-ms 60000 :memory-bytes 1073741824 :depth 10000 :namespaces :fixture})

(defn- summarize [e c tag workspace options]
  (k/summarize e c tag workspace options operation-timeout-ms))

(defn- emitted [e c tag workspace options row]
  (let [{:keys [run summary]} (summarize e c tag workspace options)]
    (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
    summary))

(defn- evaluate [e c tag workspace row]
  (let [bundle (str (get c :dir) "/" tag ".bundle")
        run (k/engine e c ["evaluate" "--config" (get c :config) "--workspace" workspace "--emit" bundle]
                      operation-timeout-ms)]
    (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
    bundle))

(defn- read-text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- substitute [e c path old new]
  (k/box e ["write" path (replace-first (read-text e c path) old new)]))

(defn- crate-workspace [e name]
  (let [c (k/start-case e name)
        p (str (get c :ws) "/foundation/crate-chain")]
    (k/add-fixture e c "crate-chain")
    (k/write-config-without-toolchains e c limits)
    (k/box e ["mkdir" (str p "/extras")])
    (k/box e ["write" (str p "/extras/first.rs") "// original glob match\n"])
    (substitute e c (str p "/build.sexp") ":refer [deftarget]" ":refer [deftarget glob]")
    (substitute e c (str p "/build.sexp") ":srcs [\"b.rs\"]" ":srcs [\"b.rs\" (glob \"extras/*.rs\")]")
    (k/box e ["append" (str p "/b.rs") "\n// base\n" "1"])
    (k/box e ["mode" "644" (str p "/b.rs")])
    (k/box e ["write" (str (get c :ws) "/toolchains.sexp") "unreadable as a toolchain catalog\n"])
    c))

(defn- edit-head [e c edit head]
  (let [p (str head "/foundation/crate-chain")]
    (k/box e ["copy" (get c :ws) head])
    (case edit
      "bytes" (substitute e c (str p "/b.rs") "// base" "// head")
      "executable" (k/box e ["mode" "744" (str p "/b.rs")])
      "glob" (k/box e ["write" (str p "/extras/second.rs") "// added glob match\n"])
      "declaration" (substitute e c (str p "/build.sexp")
                                ":optimize \"0\" :crate \"c\"" ":optimize \"1\" :crate \"c\""))))

(def through-b ["crate-chain:app" "crate-chain:b" "crate-chain:c" "crate-chain:test"])
(def through-c ["crate-chain:app" "crate-chain:c"])

(deftest edits [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [base-row "a summary needs no catalog"
          c (k/with-row base-row (fn [] (crate-workspace e "edits")))
          ws (get c :ws)
          relocated (str (get c :dir) "/second workspace")
          base-path (step log "base"
                      (k/with-row base-row (fn [] (emitted e c "base" ws [] base-row))))
          relocated-row "a summary holds nothing of where the workspace lies"
          bundle-row "with a bundle no build file is evaluated"
          edit-row "standard output of affected is affected and each label of that closure, and nothing else"]
      (step log "relocated"
        (k/with-row relocated-row
          (fn []
            (k/box e ["copy" ws relocated])
            (let [path (emitted e c "relocated" relocated [] relocated-row)]
              (is (k/same-bytes? e base-path path) relocated-row)))))
      (step log "from-bundle"
        (k/with-row bundle-row
          (fn []
            (let [bundle (evaluate e c "declarations" ws bundle-row)]
              (k/box e ["write" (str relocated "/foundation/crate-chain/build.sexp") "not a build file\n"])
              (let [path (emitted e c "from-bundle" relocated ["--declarations" bundle] bundle-row)]
                (is (k/same-bytes? e base-path path) bundle-row))))))
      (let [base (k/with-row edit-row (fn [] (k/summary e base-path)))]
        (for [[edit seed expected] [["bytes" "crate-chain:b" through-b]
                                    ["executable" "crate-chain:b" through-b]
                                    ["glob" "crate-chain:b" through-b]
                                    ["declaration" "crate-chain:c" through-c]]]
          (step log edit
            (k/with-row edit-row
              (fn []
                (let [head (str (get c :dir) "/ws-" edit)
                      _ (edit-head e c edit head)
                      summary (k/summary e (emitted e c edit head [] edit-row))
                      changes (k/changed base summary)
                      closure (k/closure base summary changes)
                      run (k/engine e c ["affected" "--config" (get c :config) "--base" ws "--head" head]
                                    operation-timeout-ms)]
                  (is (= [seed] changes) (str edit ": changed is the one label of the row"))
                  (is (= expected closure) (str edit ": closure from it is the labels of the row"))
                  (is (= 0 (get run :exit)) (str edit-row ": " (get run :stderr)))
                  (is (= (apply str (map (fn [label] (str "affected " label "\n")) closure))
                         (get run :stdout))
                      edit-row))))))
        (step log "control"
          (let [row "each judge says no, and says more for more"]
            (k/with-row row
              (fn []
                (let [path (str (get c :dir) "/bytes.summary")
                      edited (k/summary e path)]
                  (is (not (k/same-bytes? e base-path path)) (str row ": the bytes differ"))
                  (is (= [] (k/changed base base)) (str row ": no label"))
                  (is (= (into ["crate-chain:a"] through-b) (k/closure base edited ["crate-chain:a"]))
                      (str row ": the five labels of the project")))))))))))

(def self-build
  (str "(ns build {:project \"self\" :product \"self\"}\n"
       "  (:require [build.core :refer [deftarget glob]] [build.rust :refer [rust-library]]))\n"
       "(deftarget source\n"
       "  (rust-library {:edition \"2024\" :optimize \"0\" :crate \"self_source\" :flags []\n"
       "                 :features [] :cfgs [] :root \"lib.rs\"\n"
       "                 :srcs [\"lib.rs\" (glob \"*.sexp\")] :links []}))\n"))

(deftest selected-build-file [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "both are evaluated and summarized"
          c (k/with-row row (fn [] (k/start-case e "selected-build-file")))
          base (str (get c :dir) "/self-base")
          head (str (get c :dir) "/self-head")
          package "/foundation/self"]
      (step log "selected-build-file"
        (let [[[base-bundle base-summary] [head-bundle head-summary]]
              (k/with-row row
                (fn []
                  (k/write-config-without-toolchains e c limits)
                  (k/box e ["mkdir" (str base package)])
                  (k/box e ["write" (str base package "/build.sexp") self-build])
                  (k/box e ["write" (str base package "/lib.rs") "// crate root\n"])
                  (k/box e ["copy" base head])
                  (k/box e ["append" (str head package "/build.sexp") "\n; comment-only edit\n" "1"])
                  (mapv (fn [[tag ws]]
                          [(evaluate e c tag ws row) (emitted e c tag ws [] row)])
                        [["base" base] ["head" head]])))]
          (k/with-row "a comment changes no declaration"
            (fn [] (is (k/same-bytes? e base-bundle head-bundle) "a comment changes no declaration")))
          (let [changes-row "and changes the summary, where the build file is a source"
                [before after] (k/with-row changes-row (fn [] (mapv (fn [path] (k/summary e path))
                                                                  [base-summary head-summary])))]
            (is (= ["self:source"] (k/changed before after)) changes-row)
            (for [summary [before after]]
              (is (= ["build.sexp" "lib.rs"]
                     (mapv first (get-in summary [:targets "self:source" :inputs])))
                  "the build file is an input like another"))))))))

(defn- refused [e c tag ws options status code row]
  (let [{:keys [run summary]} (summarize e c tag ws options)]
    (is (= status (get run :exit)) (str row ": " (get run :stderr)))
    (is (= code (k/error-code run)) (str row ": " (get run :stderr)))
    (is (not (k/present? e summary)) (str row ": no summary"))
    run))

(defn- invalidate [e c tag project]
  (case tag
    "unknown-dependency" (substitute e c (str project "/build.sexp") ":links []"
                                     ":links [\"crate-chain:unknown\"]")
    "cycle" (substitute e c (str project "/build.sexp") ":links []" ":links [\"crate-chain:b\"]")
    "missing-input" (k/box e ["rename" (str project "/b.rs") (str (get c :dir) "/missing-input.rs")])
    "missing-source" (substitute e c (str project "/build.sexp") ":srcs [\"b.rs\""
                                 ":srcs [\"b.rs\" \"absent.rs\"")))

(deftest refusals [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [existing-row "status 2; a usage error; the file has its bytes"
          c (k/with-row existing-row (fn [] (crate-workspace e "refusals")))
          ws (get c :ws)]
      (step log "existing"
        (let [path (str (get c :dir) "/existing.summary")]
          (k/with-row existing-row
            (fn []
              (k/box e ["write" path "existing data\n"])
              (let [run (get (summarize e c "existing" ws []) :run)]
                (is (= [2 "usage" "existing data\n"]
                       [(get run :exit) (k/error-code run) (read-text e c path)])
                    existing-row))))))
      (for [tag ["unknown-dependency" "cycle" "missing-input" "missing-source"]]
        (step log tag
          (let [row (str tag ": status 1; a graph error; no summary"
                         (when (= tag "missing-source") ": a source that is not the root of its crate is required as the root is"))
                head (str (get c :dir) "/ws-" tag)
                project (str head "/foundation/crate-chain")]
            (k/with-row row
              (fn []
                (k/box e ["copy" ws head])
                (invalidate e c tag project)
                (refused e c tag head [] 1 "graph" row))))))
      (for [[tag limit] [["no-time" :time-ms] ["no-memory" :memory-bytes]]]
        (step log tag
          (let [diagnostic "error evaluation-limit-missing configuration requires every evaluation limit"
                row (str tag ": status 1; " diagnostic "; no summary")]
            (k/with-row row
              (fn []
                (k/write-config-without-toolchains e c (assoc limits limit nil))
                (let [run (refused e c tag ws [] 1 "evaluation-limit-missing" row)]
                  (is (= diagnostic (k/diagnostic run)) row))))))))))

; Bundle v4, a declaration set v4 of project/product p, and its only target.
; The export count and entries, and therefore the set length, vary.
(defn- exports-bundle [set-length exports]
  (str "48424c440204" "01000000" "0c000000666f756e646174696f6e2f70" set-length
       "48424c440104" "0100000070" "0100000070" "01000000"
       "0500000066696c6573" "0100000078" "03000000"
       "040000006b696e64" "0208000000632d686561646572"
       "04000000726f6c65" "0106000000686561646572"
       "0400000073726373" "040100000001080000006865616465722e68"
       exports))

(deftest bundle-exports [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [valid-row "status 0; a summary that is not empty; inspector bundle prints that target and that export"
          c (k/with-row valid-row
              (fn []
                (let [c (k/start-case e "bundle-exports")
                      package (str (get c :ws) "/foundation/p")]
                  (k/write-config-without-toolchains e c limits)
                  (k/box e ["mkdir" package])
                  (k/box e ["write" (str package "/header.h") "/* exported header */\n"])
                  c)))
          ws (get c :ws)]
      (for [[tag set-length exports] [["x" "72000000" "01000000010000007802"]
                                       ["y" "72000000" "01000000010000007902"]
                                       ["x-twice" "78000000" "02000000010000007802010000007802"]]]
        (step log tag
          (let [valid? (= tag "x")
                row (if valid?
                      valid-row
                      "an export names a target of its set: status 1; a graph error; no summary")
                path (str (get c :dir) "/" tag ".bundle")
                options ["--declarations" path]]
            (k/with-row row
              (fn []
                (k/box e ["write-bytes" path (exports-bundle set-length exports)])
                (if valid?
                  (let [summary (k/summary e (emitted e c tag ws options row))
                        run (k/inspector e ["bundle" path])]
                    (is (= ["p:x"] (vec (keys (get summary :targets)))) row)
                    (is (= (str "packages 1\npackage \"foundation/p\" project \"p\" product \"p\"\n"
                                "targets 1\ntarget \"x\"\nrule \"files\"\nfields 3\n"
                                "field \"kind\" atom \"c-header\"\nfield \"role\" string \"header\"\n"
                                "field \"srcs\" list 1\nitem string \"header.h\"\nexports 1\nexport \"x\" public\n")
                           (get run :stdout))
                        row))
                  (refused e c tag ws options 1 "graph" row))))))))))

(defn- backend [rule]
  (cond
    (starts-with? rule "rule \"c-") "c 1"
    (= rule "rule \"files\"") "files 2"
    (starts-with? rule "rule \"ocaml-") "ocaml 2"
    (starts-with? rule "rule \"rust-") "rust 1"
    :else nil))

(defn- declaration-mismatch [targets bundle]
  (let [labels (into (into #{} (keys targets)) (keys bundle))]
    (some (fn [label]
            (when (not= (get-in targets [label :declaration]) (get bundle label))
              label))
          (sort labels))))

(deftest repository [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "every entry has the identity of the backend of its rule"
          declaration-row "a summary holds the declaration as it was evaluated, and no other field"
          [c ws] (k/with-row row
                   (fn []
                     (let [c (k/start-case e "repository")]
                       (k/write-config-without-toolchains e c (assoc limits :namespaces :workspace))
                       [c (str (k/root e) "/repo")])))]
      (let [targets (step log "summarized"
                      (k/with-row row
                        (fn []
                          (let [targets (get (k/summary e (emitted e c "repository" ws [] row)) :targets)]
                            (for [[label entry] targets]
                              (is (= (backend (first (get entry :declaration))) (get entry :implementation))
                                  (str row ": " label)))
                            (is (= #{"c 1" "files 2" "ocaml 2" "rust 1"}
                                   (into #{} (map (fn [[_ entry]] (get entry :implementation)) targets)))
                                (str row ": each backend has one target at least"))
                            targets))))
            bundle (step log "declarations"
                     (k/with-row declaration-row
                       (fn []
                         (let [bundle (k/bundle e (evaluate e c "repository" ws declaration-row))
                               mismatch (declaration-mismatch targets bundle)]
                           (is (nil? mismatch) (str declaration-row ": " mismatch))
                           bundle))))]
        (step log "control"
          (let [row "it names that label"
                label "content-addressed-store:archive"
                declaration (get bundle label)
                missing-field (filterv (fn [line] (not= line "field \"root\" string \"src/lib.rs\""))
                                       declaration)]
            (is (and (= 1 (- (count declaration) (count missing-field)))
                     (= label (declaration-mismatch targets (assoc bundle label missing-field))))
                (str row ": " label))))))))
