(ns build.case.affected-summary
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def limits {:time-ms 60000 :memory-bytes 1073741824 :depth 10000 :namespaces :fixture})

(defn- summarize [e c tag workspace options row]
  (let [{:keys [run summary]} (k/summarize e c tag workspace options operation-timeout-ms)]
    (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
    summary))

(defn- compare-summaries [e c base head options]
  (k/engine e c (into ["affected" "--base-summary" base "--head-summary" head] options)
            operation-timeout-ms))

(defn- compare-workspaces [e c base head]
  (k/engine e c ["affected" "--config" (get c :config) "--base" base "--head" head]
            operation-timeout-ms))

(defn- affected-text [labels]
  (apply str (map (fn [label] (str "affected " label "\n")) labels)))

(def through-b (affected-text ["crate-chain:app" "crate-chain:b" "crate-chain:c" "crate-chain:test"]))
(def through-c (affected-text ["crate-chain:app" "crate-chain:c"]))

(defn- expect-report [run expected row]
  (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
  (is (= expected (get run :stdout)) row))

(defn- substitute [e c path old new]
  (let [text (t/read-file e (k/relative c path) operation-timeout-ms)]
    (k/box e ["write" path (replace-first text old new)])))

(defn- fixture [e name]
  (k/with-row "base.summary: summarize of the workspace has status 0"
    (fn []
      (let [c (k/start-case e name)
            ws (get c :ws)
            p (str ws "/foundation/crate-chain")
            build (str p "/build.sexp")]
        (k/add-fixture e c "crate-chain")
        (k/add-fixture e c "producer")
        (k/write-config-without-toolchains e c limits)
        (k/box e ["mkdir" (str p "/extras") (str p "/modules")])
        (k/box e ["write" (str p "/extras/initial.rs") "// initial glob match\n"])
        (k/box e ["write" (str p "/modules/options.sexp") "(ns crate-chain.options)\n(def optimize \"0\")\n"])
        (k/box e ["mode" "644" (str p "/b.rs")])
        (substitute e c build ":refer [deftarget]" ":refer [deftarget glob]")
        (substitute e c build "[build.rust :refer [rust-library rust-binary rust-test]]"
                    (str "[build.rust :refer [rust-library rust-binary rust-test]]\n"
                         "            [crate-chain.options :as options]"))
        (substitute e c build ":srcs [\"b.rs\"]" ":srcs [\"b.rs\" (glob \"extras/*.rs\")]")
        (substitute e c build ":optimize \"0\" :crate \"c\"" ":optimize options/optimize :crate \"c\"")
        (assoc c :base (summarize e c "base" ws [] "base.summary: summarize of the workspace has status 0"))))))

(defn- head-workspace [e c edit]
  (let [head (str (get c :dir) "/ws-" edit)
        p (str head "/foundation/crate-chain")
        options (str p "/modules/options.sexp")]
    (k/box e ["copy" (get c :ws) head])
    (case edit
      "bytes" (k/box e ["append" (str p "/b.rs") "// different bytes\n" "1"])
      "executable" (k/box e ["mode" "744" (str p "/b.rs")])
      "glob" (k/box e ["write" (str p "/extras/new.rs") "// new glob match\n"])
      "declaration" (substitute e c (str p "/build.sexp") ":optimize options/optimize" ":optimize \"1\"")
      "module" (substitute e c options "\"0\"" "\"1\"")
      "comment" (k/box e ["append" options "; unchanged convention\n" "1"]))
    head))

(deftest edits [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (fixture e "edits")]
      (for [[tag expected] [["bytes" through-b] ["executable" through-b] ["glob" through-b]
                              ["declaration" through-c] ["module" through-c] ["comment" ""]]]
        (step log tag
          (let [row (str "the two reports are the same text, which is that of the row: " tag)]
            (k/with-row row
              (fn []
                (let [head (head-workspace e c tag)
                      path (summarize e c tag head [] row)
                      workspace (compare-workspaces e c (get c :ws) head)
                      summary (compare-summaries e c (get c :base) path [])]
                  (expect-report workspace expected row)
                  (expect-report summary (get workspace :stdout) row))))))))))

(deftest products [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (fixture e "products")
          base (get c :base)
          head (step log "module"
                 (k/with-row "the filter is of the report"
                   (fn [] (summarize e c "module" (head-workspace e c "module") []
                                     "the filter is of the report"))))]
      (for [[product expected row] [["crate-chain" through-c "crate-chain: status 0; THROUGH-C"]
                                       ["chain" "" "chain has nothing affected"]]]
        (step log product
          (k/with-row row
            (fn [] (expect-report (compare-summaries e c base head ["--product" product]) expected row)))))
      (step log "absent"
        (let [row "status 1; error graph unknown product absent; standard output is empty"]
          (k/with-row row
            (fn []
              (let [run (compare-summaries e c base head ["--product" "absent"])]
                (is (= [1 "error graph unknown product absent" ""]
                       [(get run :exit) (k/diagnostic run) (get run :stdout)])
                    row)))))))))

(deftest implementation [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (fixture e "implementation")
          base (get c :base)
          copy (str (get c :dir) "/implementation.summary")]
      (step log "identity"
        (let [row "the copy is a summary that differs by that identity alone"]
          (k/with-row row
            (fn []
              (let [before (k/summary e base)
                    label "crate-chain:b"
                    entry (get-in before [:targets label])
                    updated (assoc entry :implementation "rust 9"
                                        :lines (assoc (get entry :lines) 1 "implementation \"rust 9\""))]
                (k/box e ["copy" base copy])
                (k/box e ["patch" copy (str (get entry :place)) "727573742039"])
                (let [after (k/summary e copy)]
                  (is (= (assoc-in before [:targets label] updated) after) row)
                  (is (= [label] (k/changed before after)) (str row ": changed is crate-chain:b"))
                  (is (= [] (k/declared before after)) (str row ": declared is empty"))))))))
      (step log "comparison"
        (let [row "an identity that changes affects the target and what links it"]
          (k/with-row row
            (fn [] (expect-report (compare-summaries e c base copy []) through-b row))))))))

; HBLD summary v37, one project retired of product chain, with one target old.
; The final ff is not the start of a target entry list.
(def foreign-bytes
  (str "48424c440625" "01000000" "0700000072657469726564" "05000000636861696e"
       "01000000" "030000006f6c64" "ff"))

(def chain-and-retired ["chain:app" "chain:gen" "chain:other" "retired:old"])
(def all-foreign-labels
  ["chain:app" "chain:gen" "chain:other" "crate-chain:a" "crate-chain:app" "crate-chain:b"
   "crate-chain:c" "crate-chain:test" "retired:old"])

(deftest foreign [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (fixture e "foreign")
          current (get c :base)
          other (str (get c :dir) "/foreign.summary")
          row "of another version the projects are read, and nothing after them"]
      (k/with-row row (fn [] (k/box e ["write-bytes" other foreign-bytes])))
      (for [[tag base head versions] [["foreign-base" other current "37 1"]
                                       ["foreign-head" current other "1 37"]]]
        (step log tag
          (let [reason (str "reason summary-format " versions "\n")]
            (k/with-row row
              (fn []
                (expect-report (compare-summaries e c base head [])
                               (str reason (affected-text all-foreign-labels)) row)))
            (let [row "the product is that of either summary"]
              (k/with-row row
                (fn []
                  (expect-report (compare-summaries e c base head ["--product" "chain"])
                                 (str reason (affected-text chain-and-retired)) row))))))))))

(defn- diagnoses-file? [run path]
  (starts-with? (k/diagnostic run) (str "error graph " path ": ")))

(defn- invalid-report [run path row]
  (is (= 1 (get run :exit)) (str row ": " (get run :stderr)))
  (is (diagnoses-file? run path) row)
  (is (= "" (get run :stdout)) (str row ": standard output is empty")))

(deftest invalid [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (fixture e "invalid")
          base (get c :base)
          dir (get c :dir)
          not-summary (str dir "/not-summary")
          truncated (str dir "/truncated")
          absent (str dir "/absent")
          row "a file that is no summary is refused, and named"]
      (step log "invalid-files"
        (k/with-row row
          (fn []
            (k/box e ["write" not-summary "not a summary\n"])
            (k/box e ["copy" base truncated])
            (k/box e ["resize" truncated "10"])
            (for [path [not-summary truncated absent]
                    [a b] [[path base] [base path]]]
              (invalid-report (compare-summaries e c a b []) path row)))))
      (step log "base-first"
        (let [row "the base is read first"]
          (k/with-row row
            (fn []
              (let [run (compare-summaries e c not-summary absent [])]
                (invalid-report run not-summary row)
                (is (not (diagnoses-file? run absent)) row)))))))))

(defn- invalid-subsets [c]
  (let [ws (get c :ws)
        base (get c :base)
        workspace-options ["--config" (get c :config) "--base" ws "--head" ws]
        summary-options ["--base-summary" base "--head-summary" base]
        subsets (reduce (fn [acc option] (into acc (map (fn [prior] (into prior option)) acc)))
                        [[]] (partition 2 (into workspace-options summary-options)))]
    (filterv (fn [options] (not (contains? #{workspace-options summary-options} options))) subsets)))

(deftest usage [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (fixture e "usage")
          base (get c :base)
          whole ["--base-summary" base "--head-summary" base "--product" "chain"]
          subsets (invalid-subsets c)
          duplicates (mapv (fn [option] (into whole option))
                           [["--base-summary" base] ["--head-summary" base] ["--product" "chain"]])
          relatives [["--base-summary" "base.summary" "--head-summary" base]
                     ["--base-summary" base "--head-summary" "base.summary"]]
          row "each has status 2 and a usage error"]
      (step log "usage"
        (k/with-row row
          (fn []
            (is (= [30 3 2] (mapv count [subsets duplicates relatives]))
                "30 incomplete or mixed, 3 duplicate and 2 relative command lines")
            (let [observed (mapv (fn [options]
                                   (let [run (k/engine e c (into ["affected"] options) operation-timeout-ms)]
                                     (is (= [2 "usage"] [(get run :exit) (k/error-code run)])
                                         (str row ": " (pr-str options) ": " (get run :stderr)))
                                     run))
                                 (concat subsets duplicates relatives))]
              (is (= 35 (count observed)) "35 command lines have status 2 and a usage error"))))))))

(def convention-user
  (str "(ns build {:project \"convention-user\" :product \"convention\"}\n"
       "  (:require [build.core :refer [deftarget]]\n"
       "            [build.rust :refer [rust-library]]\n"
       "            [convention.shared :refer [shared-fields]]))\n"
       "(def library-fields\n"
       "  {:edition \"2024\" :optimize \"0\" :flags [] :features [] :links []\n"
       "   :root \"value.rs\" :srcs [\"value.rs\"]})\n"
       "(deftarget alpha (rust-library (merge library-fields shared-fields {:crate \"alpha\"})))\n"
       "(deftarget beta (rust-library (merge library-fields shared-fields {:crate \"beta\"})))\n"
       "(deftarget dependent\n"
       "  (rust-library (merge library-fields {:crate \"dependent\" :cfgs [] :root \"dependent.rs\"\n"
       "                                       :srcs [\"dependent.rs\"] :links [alpha]})))\n"
       "(deftarget unrelated (rust-library (merge library-fields {:crate \"unrelated\" :cfgs []})))\n"))

(defn- convention-workspace [e c]
  (let [ws (get c :ws)
        library (str ws "/foundation/convention-library")
        user (str ws "/foundation/convention-user")
        options (str library "/modules/options.sexp")]
    (k/box e ["mkdir" (str library "/modules") user])
    (k/box e ["write" (str library "/build.sexp") "(ns build {:project \"convention-library\" :product \"convention\"})\n"])
    (k/box e ["write" (str library "/modules/shared.sexp")
              (str "(ns convention.shared {:export :product}\n"
                   "  (:require [convention.options :refer [settings]]))\n"
                   "(def shared-fields settings)\n")])
    (k/box e ["write" options "(ns convention.options)\n(def settings {:cfgs []})\n"])
    (k/box e ["write" (str user "/build.sexp") convention-user])
    (k/box e ["write" (str user "/value.rs") "pub const VALUE: u8 = if cfg!(changed) { 2 } else { 1 };\n"])
    (k/box e ["write" (str user "/dependent.rs") "pub const VALUE: u8 = alpha::VALUE;\n"])
    options))

(defn- compare-versions [e c before after changes closure]
  (let [row "a module that a module requires reaches the fields of who uses the first"
        base (get before :summary)
        head (get after :summary)]
    (k/with-row row
      (fn []
        (let [a (k/summary e base)
              b (k/summary e head)
              observed (k/changed a b)]
          (is (= changes observed) (str row ": changed"))
          (is (= changes (k/declared a b)) (str row ": declared"))
          (is (= closure (k/closure a b observed)) (str row ": closure")))))
    (let [row "each report is affected and the labels of that closure, and nothing else"
          expected (affected-text closure)]
      (k/with-row row
        (fn []
          (expect-report (compare-workspaces e c (get before :workspace) (get after :workspace)) expected row)
          (expect-report (compare-summaries e c base head []) expected row))))))

(defn- convention-version [e c log tag edit before changes closure compiled]
  (step log tag
    (let [workspace (str (get c :dir) "/ws-" tag)
          bundle (str (get c :dir) "/" tag ".bundle")
          row "evaluate; summarize --declarations of that bundle; summarize of the workspace"
          version (k/with-row row
                    (fn []
                      (edit)
                      (k/box e ["copy" (get c :ws) workspace])
                      (let [run (k/engine e c ["evaluate" "--config" (get c :config)
                                               "--workspace" workspace "--emit" bundle]
                                          operation-timeout-ms)]
                        (is (= 0 (get run :exit)) (str row ": " (get run :stderr))))
                      (let [bundled (summarize e c tag workspace ["--declarations" bundle] row)
                            summary (summarize e c (str "workspace-" tag) workspace [] row)]
                        (is (k/same-bytes? e bundled summary) (str row ": the two summaries have the same bytes"))
                        {:workspace workspace :summary bundled :bundle bundle})))]
      (when (some? before)
        (compare-versions e c before version changes closure))
      (let [row "what is affected is what runs"]
        (k/with-row row
          (fn []
            (let [run (get (k/build e c (str "build-" tag) ["--product" "convention"] [] k/build-timeout-ms) :run)
                  executed (for [[verb label action _] (k/actions run) :when (= verb "executed")]
                             [label action])]
              (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
              (is (= (mapv (fn [label] [label "compile"]) compiled) (vec (sort executed))) row)))))
      version)))

(deftest transitive-convention [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [[c options] (k/with-row
                        "evaluate; summarize --declarations of that bundle; summarize of the workspace"
                        (fn []
                          (let [c (k/start-case e "transitive-convention")]
                            [c (convention-workspace e c)])))
          users ["convention-user:alpha" "convention-user:beta"]
          through-users (conj users "convention-user:dependent")]
      (k/with-row "what is affected is what runs"
        (fn []
          (k/stand-in-toolchain e c [])
          (k/write-config e c (assoc limits :toolchain-root (get c :toolchain)))
          (k/create-store e c)))
      (let [base (convention-version e c log "base" (constantly nil) nil [] []
                                     (conj through-users "convention-user:unrelated"))
            field (convention-version e c log "field" (fn [] (substitute e c options ":cfgs []" ":cfgs [\"changed\"]"))
                                      base users through-users through-users)
            comment (convention-version e c log "comment"
                                        (fn [] (k/box e ["append" options "; unchanged convention\n" "1"]))
                                        field [] [] [])]
        (step log "control"
          (let [row "the bundles of field and of comment have the same bytes, and so have their summaries"]
            (k/with-row row
              (fn []
                (is (k/same-bytes? e (get field :bundle) (get comment :bundle)) row)
                (is (k/same-bytes? e (get field :summary) (get comment :summary)) row))))
          (let [row "the bundle of field has other bytes than that of base"]
            (k/with-row row
              (fn []
                (is (not (k/same-bytes? e (get field :bundle) (get base :bundle))) row)))))))))
