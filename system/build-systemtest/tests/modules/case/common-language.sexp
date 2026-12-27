(ns build.case.common-language
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def other ["chain:other"])
(def alpha ["equal:alpha"])
(def ordinary-memory 1073741824)
(def catalog-memory 2097152)

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- lines-text [lines]
  (apply str (map (fn [line] (str line "\n")) lines)))

(defn- setup [e name fixture memory store?]
  (let [c (k/start-case e name)]
    (when fixture (k/add-fixture e c fixture))
    (k/stand-in-toolchain e c [])
    (k/write-config e c {:time-ms 60000 :memory-bytes memory :depth 10000
                        :namespaces :fixture :toolchain-root (get c :toolchain)})
    (when store? (k/create-store e c))
    c))

(defn- evaluate [e c bundle]
  (k/engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws)
                 "--emit" bundle] operation-timeout-ms))

(defn- plan-other [e c tag]
  (k/plan e c tag [] other operation-timeout-ms))

(defn- compile-action [planned project target]
  (str (get planned :actions) "/" project "/" target "/compile.action"))

(defn- check-status [row expected run]
  (is (= expected (get run :exit))
      (str row ": status " expected ", observed " (get run :exit) ": " (get run :stderr))))

(defn- check-diagnostic [row expected run]
  (let [observed (k/diagnostic run)]
    (is (= expected observed)
        (str row ": whole diagnostic: expected " (pr-str expected) ", observed " (pr-str observed)))))

(defn- check-evaluation [e c bundle row status run]
  (check-status row status run)
  (is (not (k/present? e bundle)) (str row ": no bundle")))

(defn- check-plan-pair [e row a b]
  (check-status row 0 (get a :run))
  (check-status row 0 (get b :run))
  (is (= (get-in a [:run :stdout]) (get-in b [:run :stdout]))
      (str row ": the same standard output"))
  (is (k/same-bytes? e (compile-action a "chain" "other") (compile-action b "chain" "other"))
      (str row ": the same bytes of compile.action")))

(defn- refused [e c row labels]
  (let [b (k/build e c row [] labels k/build-timeout-ms)
        finding (k/refused-whole e c b)]
    (is (nil? finding) (str row ": refused whole: " finding))
    (get b :run)))

(deftest config [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [{:keys [dir ws config] :as c}
          (k/with-row "version-2" (fn [] (setup e "config" "producer" ordinary-memory false)))
          valid (k/with-row "version-2" (fn [] (text e c config)))
          lines (split-lines valid)
          without (fn [option] (lines-text (remove (fn [line] (starts-with? line option)) lines)))
          inside (str ws "/system/extra")
          missing (str dir "/system/missing")
          malformed (str "error config " config ": malformed or duplicate line ")]
      (for [[row changed status diagnostic]
            [["version-2" (replace-first valid "build-engine-config 3" "build-engine-config 2")
              2 (str malformed 1)]
             ["no-depth" (without "eval-depth-limit ")
              1 "error evaluation-limit-missing configuration requires every evaluation limit"]
             ["no-library" (without "language-library ")
              2 (str "error config " config ": missing language-library")]
             ["relative-project" (str valid "namespace-project system/extra\n")
              2 (str malformed (inc (count lines)))]
             ["missing-project" (str valid "namespace-project " missing "\n")
              1 (str "error graph " missing ": No such file or directory")]
             ["inside-workspace" (str valid "namespace-project " inside "\n")
              1 (str "error graph " inside ": external project inside the workspace")]]]
        (step log row
          (k/with-row row
            (fn []
              (when (= row "inside-workspace") (k/box e ["mkdir" inside]))
              (let [bundle (str dir "/" row ".bundle")
                    _ (k/box e ["write" config changed])
                    run (evaluate e c bundle)]
                (check-evaluation e c bundle row status run)
                (check-diagnostic row diagnostic run))))))
      (let [row "The two plans print the same standard output"
            action (step log "library paths"
                     (k/with-row row
                       (fn []
                         (let [source (str (k/root e) "/repo/foundation/sexp-lang")
                               library (str ws "/foundation/sexp-lang")
                               _ (k/box e ["write" config valid])
                               absolute (plan-other e c "absolute")
                               _ (k/box e ["mkdir" library])
                               _ (k/box e ["copy" (str source "/modules") (str library "/modules")])
                               _ (k/box e ["write" (str library "/build.sexp")
                                           "(ns build {:project \"sexp-lang\" :product \"sexp-lang\"})\n"])
                               _ (k/box e ["write" config
                                           (replace-first valid (str "language-library " source "\n")
                                                          "language-library foundation/sexp-lang\n")])
                               relative (plan-other e c "relative")]
                           (check-plan-pair e row absolute relative)
                           (compile-action absolute "chain" "other")))))]
        (step log "control"
          (k/with-row "same-bytes? says no of that action and of the configuration"
            (fn []
              (is (not (k/same-bytes? e action config))
                  "same-bytes? says no of that action and of the configuration"))))))))

(defn- client [e c body]
  (let [dir (str (get c :ws) "/system/client")
        path (str dir "/build.sexp")]
    (k/box e ["mkdir" dir])
    (k/box e ["write" path (str "(ns build {:project \"client\" :product \"client\"}\n" body)])
    path))

(defn- project-modules [e dir project product]
  (let [modules (str dir "/modules")]
    (k/box e ["mkdir" modules])
    (k/box e ["write" (str dir "/build.sexp")
              (str "(ns build {:project \"" project "\" :product \"" product "\"})\n")])
    modules))

(deftest imports [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[row layer api middle require code site detail]
            [["higher-layer" "infrastructure" "(ns bench.api {:export :public})\n" nil
              "[bench.api]" "evaluation-load" :require
              "namespace bench.api cannot be required from build: bench.api is in layer infrastructure, above what project client in system may require"]
             ["hidden-namespace" "system" "(ns bench.api)\n" nil
              "[bench.api]" "evaluation-load" :require
              "namespace bench.api cannot be required from build: bench.api is private to project provider"]
             ["private-name" "system" "(ns bench.api {:export :public})\n(def ^:private secret 1)\n" nil
              "[bench.api :refer [secret]]" "evaluation-analysis" :refer "secret is private to bench.api"]
             ["import-cycle" "system" "(ns bench.api {:export :public}\n  (:require [bench.middle]))\n"
              "(ns bench.middle\n  (:require [bench.api]))\n"
              "[bench.api]" "evaluation-load" :middle "cyclic require: bench.api -> bench.middle -> bench.api"]]]
      (step log row
        (k/with-row row
          (fn []
            (let [c (setup e row "producer" ordinary-memory true)
                  path (client e c (str "  (:require " require "))\n"))
                  modules (project-modules e (str (get c :ws) "/" layer "/provider") "provider" "bench")
                  middle-path (str modules "/middle.sexp")
                  loc (cond
                        (= :require site) (str path ":2:13")
                        (= :refer site) (str path ":2:32")
                        :else (str middle-path ":2:13"))]
              (k/box e ["write" (str modules "/api.sexp") api])
              (when middle (k/box e ["write" middle-path middle]))
              (check-diagnostic row (str "error " code " " loc ": " detail)
                                (refused e c row other)))))))
    (step log "artifact-cycle"
      (k/with-row "artifact-cycle"
        (fn []
          (let [c (setup e "artifact-cycle" "crate-chain" ordinary-memory true)
                path (str (get c :ws) "/foundation/crate-chain/build.sexp")]
            (k/box e ["write" path (replace-first (text e c path) ":links []"
                                                  ":links [\"crate-chain:b\"]")])
            (check-diagnostic "artifact-cycle" "error graph cycle in target graph"
                              (refused e c "artifact-cycle" ["crate-chain:a"]))))))))

(deftest library-error [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "evaluate: status 1; no bundle"
              (fn [] (setup e "library-error" "producer" ordinary-memory true)))
          [path modules] (k/with-row "evaluate: standard error is the seven lines"
                           (fn []
                             [(client e c "  (:require [bench.middle]))\n")
                              (project-modules e (str (get c :ws) "/system/provider") "provider" "bench")]))
          middle (str modules "/middle.sexp")
          leaf (str modules "/leaf.sexp")
          expected (lines-text
                     [(str "error evaluation-runtime " leaf ":2:32: first: argument 1: expected a sequence, got integer")
                      (str "  in first (" leaf ":2:32)")
                      (str "  expanding fail-now (" leaf ":3:24)")
                      (str "  in fail (" leaf ":4:1)")
                      (str "  required by bench.middle (" middle ":2:13)")
                      (str "  required by build (" path ":2:13)")
                      (str "  evaluating " path)])]
      (step log "evaluate"
        (k/with-row "evaluate: standard error is the seven lines"
          (fn []
            (k/box e ["write" middle "(ns bench.middle {:export :public}\n  (:require [bench.leaf]))\n"])
            (k/box e ["write" leaf (str "(ns bench.leaf)\n"
                                       "(def ^:macro fail-now (fn* [] `(first 42)))\n"
                                       "(def fail (fn* fail [] (fail-now)))\n(fail)\n")])
            (let [bundle (str (get c :dir) "/library.bundle")
                  run (evaluate e c bundle)]
              (check-evaluation e c bundle "evaluate" 1 run)
              (is (= expected (get run :stderr))
                  (str "evaluate: standard error is the seven lines: " (get run :stderr)))))))
      (step log "build"
        (k/with-row "build: refused whole; the same seven lines"
          (fn []
            (let [run (refused e c "build" other)]
              (is (= expected (get run :stderr))
                  (str "build: refused whole; the same seven lines: " (get run :stderr))))))))))

; Keep the catalog data from the support and the four source lines of the shell fixture.
(def four-line-catalog (replace-first k/catalog ")\n  (pins)" ") (pins)"))

(deftest catalog [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "commented: status 0, twice"
              (fn [] (setup e "catalog" "producer" ordinary-memory false)))
          path (str (get c :ws) "/toolchains.sexp")]
      (step log "commented"
        (k/with-row "commented: the same standard output; the same bytes of compile.action"
          (fn []
            (k/box e ["write" path four-line-catalog])
            (let [plain (plan-other e c "plain")]
              (k/box e ["write" path (str "; catalog comment\n#_ (ignored symbol)\n"
                                          four-line-catalog "; after the catalog forms\n")])
              (check-plan-pair e "commented" plain (plan-other e c "commented"))))))
      (for [[row catalog-text detail]
              [["quote" (str four-line-catalog "'(toolchain rust)\n") "5:1: not a data value: quote"]
               ["wrong-header" (replace-first four-line-catalog "(toolchain-catalog 2)" "(toolchain-catalog 3)")
                "1:1: expected (toolchain-catalog 2) as the first form"]
               ["unclosed" (str four-line-catalog "(toolchain rust\n")
                "5:1: unexpected end of input: unclosed ( opened here"]]]
        (step log row
          (k/with-row row
            (fn []
              (let [c (setup e row "producer" ordinary-memory true)
                    path (str (get c :ws) "/toolchains.sexp")]
                (k/box e ["write" path catalog-text])
                (check-diagnostic row (str "error toolchain " path ":" detail)
                                  (refused e c row other)))))))
      (step log "required"
        (k/with-row "required"
          (fn []
            (let [c (setup e "required" "producer" ordinary-memory true)
                  path (client e c "  (:require [client.toolchains]))\n")]
              (check-diagnostic
                "required"
                (str "error evaluation-load " path ":2:13: namespace client.toolchains cannot be found: "
                     "no project of product client has modules/toolchains.sexp")
                (refused e c "required" other)))))))))

(def later-component "(component later (members) (pins) (extra))\n")

(deftest catalog-validation [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[row open close detail]
            [["discarded" "#_ \"" "\"" ":6:35: unknown field extra"]
             ["charged" "(component unused (members (file \"" "\")) (pins))"
              ": reading the catalog exceeded its memory limit"]]]
      (step log row
        (k/with-row row
          (fn []
            (let [c (setup e row "producer" catalog-memory true)
                  path (str (get c :ws) "/toolchains.sexp")]
              (k/box e ["write" path (str four-line-catalog open)])
              (k/box e ["append" path "a/" "39999"])
              (k/box e ["append" path (str "z" close "\n" later-component) "1"])
              (check-diagnostic row (str "error toolchain " path detail) (refused e c row other)))))))
    (step log "locations"
      (for [[tag token detail]
              [["keyword" ":bad" "5:1: expected identifier"]
               ["boolean" "false" "5:1: expected identifier"]
               ["nil" "nil" "5:1: expected identifier"]
               ["integer" "42" "5:1: expected identifier"]
               ["string" "\"bad\"" "5:1: expected identifier"]
               ["symbol" "Bad" "6:4: invalid name Bad"]]]
        (let [row (str "locations: " token)]
          (k/with-row row
            (fn []
              (let [c (setup e tag "producer" ordinary-memory true)
                    path (str (get c :ws) "/toolchains.sexp")]
                (k/box e ["write" path (str four-line-catalog "(component\n   " token "\n   (members)\n   (pins))\n")])
                (check-diagnostic row (str "error toolchain " path ":" detail) (refused e c tag other))))))))))

(deftest native [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[tag forms code location detail]
            [["unregistered-namespace" "  (:require [build.unregistered-native]))\n" "evaluation-load" "2:13"
              "namespace build.unregistered-native cannot be found: no project of product build has modules/unregistered-native.sexp"]
             ["unregistered-rule" "  (:require [build.native :as native]))\n(native/unregistered-rule {})\n"
              "evaluation-analysis" "3:2" "unresolved symbol: native/unregistered-rule"]]]
      (step log tag
        (let [row (first (split-lines forms))]
          (k/with-row row
            (fn []
              (let [c (setup e tag "producer" ordinary-memory true)
                    path (client e c forms)]
                (check-diagnostic row (str "error " code " " path ":" location ": " detail)
                                  (refused e c tag other))))))))))

(def equal-manifest
  (lines-text ["(ns build {:project \"equal\" :product \"equal\"}"
               "  (:require [build.core :refer [deftarget]]"
               "            [build.rust :refer [rust-library]]"
               "            [build.native :as native]))"
               "(def shared"
               "  (rust-library {:edition \"2024\" :optimize \"0\" :crate \"same\" :flags []"
               "                 :features [] :cfgs [] :root \"same.rs\" :srcs [\"same.rs\"] :links []}))"
               "(deftarget alpha shared)"
               "(deftarget beta shared)"]))

(defn- equal-project [e c tail]
  (let [dir (str (get c :ws) "/foundation/equal")
        path (str dir "/build.sexp")]
    (k/box e ["mkdir" dir])
    (k/box e ["write" (str dir "/same.rs") "pub fn witness() {}\n"])
    (k/box e ["write" path (str equal-manifest tail)])
    path))

(defn- consumer [link]
  (str "(deftarget consumer\n"
       "  (rust-library {:edition \"2024\" :optimize \"0\" :crate \"l_consumer\" :flags []"
       " :features [] :cfgs [] :root \"same.rs\" :srcs [\"same.rs\"] :links [" link "]}))\n"))

(defn- planned-actions [run]
  (filterv (fn [fields] (= "action" (first fields)))
           (map (fn [line] (split line " " 4)) (split-lines (get run :stdout)))))

(defn- summary-inputs [summary label]
  (mapv first (get-in summary [:targets label :inputs])))

(deftest targets [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "equal"
      (k/with-row "equal: two names of one value are two targets of one action"
        (fn []
          (let [c (setup e "equal" nil ordinary-memory false)
                _ (equal-project e c "")
                p (k/plan e c "equal" ["--product" "equal"] [] operation-timeout-ms)
                run (get p :run)
                alpha-action (compile-action p "equal" "alpha")
                beta-action (compile-action p "equal" "beta")
                key (k/key-of run "action" "equal:alpha" "compile")]
            (check-status "equal: plan" 0 run)
            (is (and (some? key)
                     (= [["action" "equal:alpha" "compile" key] ["action" "equal:beta" "compile" key]]
                        (vec (sort (planned-actions run)))))
                "equal: an action line for each of equal:alpha and equal:beta under the same key")
            (is (k/same-bytes? e alpha-action beta-action)
                "equal: the two compile.action have the same bytes")
            (let [s (k/summarize e c "equal" (get c :ws) [] operation-timeout-ms)]
              (check-status "equal: summarize" 0 (get s :run))
              (let [decoded (k/summary e (get s :summary))]
                (is (= [["same.rs"] ["same.rs"]] (mapv (fn [label] (summary-inputs decoded label))
                                                     ["equal:alpha" "equal:beta"]))
                    "equal: each of the two entries of the summary has one input, same.rs")
                (step log "control"
                  (is (not= ["same.rs"] (summary-inputs decoded "equal:consumer"))
                      "control: the summary has no input for a target absent from this plan"))))))))
    (for [[row tail detail]
            [["unnamed-target" (consumer "shared")
              "11:3: rust-library: field :links: a target value that deftarget has not named cannot be referenced"]
             ["unbound-target" (str "(def ghost (native/target \"ghost\" shared))\n" (consumer "ghost"))
              "11:12: consumer references the target value ghost, which no deftarget of this build file binds"]
             ["invalid-export" "(deftarget ^{:export :private} private-export shared)\n"
              "10:32: private-export: :export must be :product or :public"]]]
      (step log row
        (k/with-row row
          (fn []
            (let [c (setup e row nil ordinary-memory true)
                  path (equal-project e c tail)]
              (check-diagnostic row (str "error evaluation-invalid " path ":" detail)
                                (refused e c row alpha)))))))))

(def options-body "(ns conventions.options {:export :public})\n(def flags [])\n")

(defn- use-options [e c external-projects path content]
  (let [manifest (str (get c :ws) "/foundation/chain/build.sexp")
        [before target] (split (text e c manifest) "(deftarget other" 2)]
    (k/box e ["write" manifest
              (str (replace-first before "[build.rust :refer [rust-staticlib rust-binary]]))"
                                   "[build.rust :refer [rust-staticlib rust-binary]]\n            [conventions.options :as options]))")
                   "(deftarget other" (replace-first target ":flags []" ":flags options/flags"))])
    (k/box e ["append" (get c :config)
              (lines-text (map (fn [project] (str "namespace-project " project)) external-projects)) "1"])
    (k/stand-in-toolchain e c [(str "once " (get c :dir) "/mutated") (str "append " path " " content) "end"])
    manifest))

(defn- planned-key [e c]
  (let [run (get (plan-other e c "planned") :run)
        key (k/key-of run "action" "chain:other" "compile")]
    (check-status "planned" 0 run)
    (is (and (some? key) (= [["action" "chain:other" "compile" key]] (planned-actions run)))
        "planned: one key for chain:other compile")
    key))

(defn- build-other [e c tag]
  (k/build e c tag [] other k/build-timeout-ms))

(defn- rejected [e c tag key b]
  (let [{:keys [run requests out]} b]
    (check-status tag 1 run)
    (check-diagnostic tag (str "error inputs-changed " (get c :ws) " changed during the build") run)
    (is (= [key] requests) (str tag ": one request under the planned key"))
    (is (= [["rejected" "chain:other" "compile" key]] (k/actions run))
        (str tag ": chain:other rejected under the planned key"))
    (is (empty? (k/files-below e (str (get c :index) "/entries")))
        (str tag ": no entry in the index"))
    (is (contains? #{[[out "absent"]] [[out "directory"]]} (k/listing e [out]))
        (str tag ": nothing under its output"))))

(deftest watch [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "planned: status 0, and one key"
              (fn [] (setup e "watch" "producer" ordinary-memory true)))
          dir (str (get c :dir) "/external/system/conventions")
          path (str dir "/modules/options.sexp")
          comment "; changed by the compiler launcher"
          key (step log "planned"
                (k/with-row "planned: status 0, and one key"
                  (fn []
                    (project-modules e dir "conventions" "conventions")
                    (k/box e ["write" path options-body])
                    (use-options e c [dir] path comment)
                    (planned-key e c))))]
      (step log "changed"
        (k/with-row "changed: the last line of the module is the comment"
          (fn []
            (let [b (build-other e c "changed")]
              (is (= comment (last (split-lines (text e c path))))
                  "changed: the last line of the module is the comment")
              (rejected e c "changed" key b)))))
      (let [stable (step log "stable"
                     (k/with-row "stable: the line executed chain:other compile K"
                       (fn []
                         (let [b (build-other e c "stable")]
                           (check-status "stable" 0 (get b :run))
                           (is (= [["executed" "chain:other" "compile" key]] (k/actions (get b :run)))
                               "stable: the line executed chain:other compile K")
                           b))))]
        (step log "control"
          (k/with-row "stable: refused-whole of this build names its status"
            (fn []
              (is (= "the build exits with status 1" (k/refused-whole e c stable))
                  "stable: refused-whole of this build names its status")
              (is (= [key] (get stable :requests)) "control: one successful request under the planned key")
              (is (k/present? e (k/entry-path c key)) "control: the stable build has an index entry")
              (is (seq (k/files-below e (get stable :out))) "control: the stable build restored a file"))))))))

(deftest external-candidate [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "missing-project"
              (fn [] (setup e "external-candidate" "producer" ordinary-memory true)))
          provider (str (get c :dir) "/external/system/provider")
          alternate (str (get c :dir) "/external/system/alternate")
          candidate (str alternate "/modules/options.sexp")
          contents "(ns conventions.options {:export :public}) (def flags [])"
          manifest (step log "missing-project"
                     (k/with-row "missing-project"
                       (fn []
                         (let [modules (project-modules e provider "provider" "conventions")
                               _ (k/box e ["write" (str modules "/options.sexp") options-body])
                               manifest (use-options e c [provider alternate] candidate contents)]
                           (check-diagnostic "missing-project" (str "error graph " alternate ": No such file or directory")
                                             (refused e c "missing-project" other))
                           manifest))))
          key (step log "planned"
                (k/with-row "planned: the one project that has the module provides it"
                  (fn []
                    (project-modules e alternate "alternate" "conventions")
                    (planned-key e c))))]
      (step log "appeared"
        (k/with-row "appeared: A/modules/options.sexp is a file that is not empty"
          (fn []
            (let [b (build-other e c "appeared")]
              (is (= [candidate (str "file plain " (inc (count contents)))]
                     (first (k/listing e [candidate])))
                  "appeared: A/modules/options.sexp is a file that is not empty")
              (rejected e c "appeared" key b)))))
      (step log "ambiguous"
        (k/with-row "ambiguous"
          (fn []
            (check-diagnostic "ambiguous"
                              (str "error evaluation-load " manifest ":5:13: namespace conventions.options "
                                   "cannot be found: modules/options.sexp is in projects alternate and provider of product conventions")
                              (get (plan-other e c "ambiguous") :run))))))))
