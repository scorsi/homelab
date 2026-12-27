(ns build.case.products
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def kit ["--product" "kit"])
(def tool "kit-tool:main")
(def outside "outside:main")
(def check "kit-tool:check")
(def core-line "(deftarget ^{:export :public} core (library \"kit_api\" \"core.rs\" []))")
(def invalid-target "(def ^{:build/target true :export :public} missing nil)\n")

(defn- setup [e name]
  (let [c (k/start-case e name)]
    (k/add-fixture e c "products")
    (k/stand-in-toolchain e c [])
    (k/write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                        :namespaces :fixture :toolchain-root (get c :toolchain)})
    (k/create-store e c)
    c))

(defn- source [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- edit [e path text before after]
  (let [edited (replace-first text before after)]
    (is (not= text edited) (str "the fixture contains " before))
    (k/box e ["write" path edited])))

(defn- status [run expected row]
  (is (= expected (get run :exit))
      (str row ": status " expected ": " (get run :stderr))))

(defn- execute-output [e built path row]
  (status (t/run e (assoc t/plain-fields :arguments [(str (get built :out) "/" path)])
                 operation-timeout-ms)
          0 (str row ": " path " exits with status 0")))

(defn- nonempty-file? [e path]
  (let [[kind _ size] (split (second (first (k/listing e [path]))) " ")]
    (and (= kind "file") (some? size) (not= "0" size))))

(defn- move-kit [e ws layer]
  (let [destination (str ws "/" layer)]
    (k/box e ["mkdir" destination])
    (for [project ["kit-lib" "kit-tool"]]
      (k/box e ["rename" (str ws "/foundation/" project) (str destination "/" project)]))))

(defn- affected [e c base options expected row]
  (let [run (k/engine e c (into ["affected" "--config" (get c :config)
                                 "--base" base "--head" (get c :ws)] options)
                      operation-timeout-ms)]
    (status run 0 row)
    (is (= expected (get run :stdout))
        (str row ": affected prints exactly " (pr-str expected) "; observed " (pr-str (get run :stdout))))))

(deftest selection [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [{:keys [ws dir] :as c} (k/with-row "product: prepare the stand-in and the fixture"
                                   (fn [] (setup e "products-selection")))
          base (str dir "/base")
          bundle (str dir "/kit.bundle")]
      (step log "product"
        (k/with-row "product: a product is every target of its members, the private ones included"
          (fn []
            (let [{:keys [run requests launches out] :as b}
                  (k/build e c "product" kit [tool] k/program-build-ms)]
              (status run 0 "product")
              (is (= [7 1 6] [(count requests) (k/requests-of-kind b "test-run") launches])
                  "product: seven requests, one of them a test-run; six launches")
              (is (some? (k/key-of run "executed" check "run")) "product: kit-tool:check run executed")
              (execute-output e b "kit-tool/main/kit-tool" "product")
              (is (not (k/present? e (str out "/outside"))) "product: OUT/outside is absent")
              (is (nonempty-file? e (str out "/kit-lib/secret/libkit_secret.rlib"))
                  "product: OUT/kit-lib/secret/libkit_secret.rlib is a file that is not empty")))))
      (step log "bundle"
        (k/with-row "bundle: status 0, twice; no request; kit-tool:check run hit"
          (fn []
            (status (k/engine e c ["evaluate" "--config" (get c :config) "--workspace" ws "--emit" bundle]
                              operation-timeout-ms)
                    0 "bundle: evaluate")
            (let [{:keys [run requests]} (k/build e c "bundle" (into ["--declarations" bundle] kit)
                                                   [] k/build-timeout-ms)]
              (status run 0 "bundle: build")
              (is (empty? requests) "bundle: no request")
              (is (some? (k/key-of run "hit" check "run")) "bundle: kit-tool:check run hit")))))
      (step log "plan"
        (k/with-row "plan: status 0; an action line for the compile of kit-lib:alternate and kit-tool:check"
          (fn []
            (let [{:keys [run actions]} (k/plan e c "p1" kit [] operation-timeout-ms)]
              (status run 0 "plan")
              (is (some? (k/key-of run "action" "kit-lib:alternate" "compile"))
                  "plan: an action line for the compile of kit-lib:alternate, which nothing links")
              (is (some? (k/key-of run "action" check "compile"))
                  "plan: an action line for the compile of kit-tool:check")
              (is (some (fn [line] (= "pending kit-tool:check run" line)) (split-lines (get run :stdout)))
                  "plan: the line pending kit-tool:check run")
              (is (not (k/present? e (str actions "/outside"))) "plan: p1.actions/outside is absent")))))
      (let [external
            (step log "external"
              (k/with-row "external: a public export is used across a product and a layer"
                (fn []
                  (let [{:keys [run requests] :as b}
                        (k/build e c "external" [] [outside] k/build-timeout-ms)]
                    (status run 0 "external")
                    (is (= 1 (count requests)) "external: one request")
                    (execute-output e b "outside/main/outside" "external")
                    (let [key (k/key-of run "executed" outside "compile")]
                      (is (some? key) "external: outside:main executed")
                      key)))))]
        (step log "moved"
          (k/with-row "moved: a product that moves whole keeps its keys"
            (fn []
              (k/box e ["copy" ws base])
              (move-kit e ws "system")
              (let [{:keys [run requests]} (k/build e c "moved" kit [outside] k/build-timeout-ms)]
                (status run 0 "moved: build")
                (is (empty? requests) "moved: no request")
                (is (= external (k/key-of run "hit" outside "compile"))
                    "moved: outside:main hit under the key that external executed"))
              (affected e c base [] "" "moved")))))
      (step log "exported"
        (k/with-row "exported: exactly affected kit-tool:main and affected outside:main; filtered, exactly affected kit-tool:main"
          (fn []
            (let [lib (str ws "/system/kit-lib/build.sexp")]
              (edit e lib (source e c lib) "(deftarget alternate " "(deftarget ^{:export :public} alternate "))
            (for [project ["/system/kit-tool" "/infrastructure/outside"]]
              (let [path (str ws project "/build.sexp")]
                (edit e path (source e c path) "kit-lib:core" "kit-lib:alternate")))
            (affected e c base [] "affected kit-tool:main\naffected outside:main\n" "exported")
            (affected e c base kit "affected kit-tool:main\n" "exported: --product kit"))))
      (step log "removed"
        (k/with-row "removed: a product that only the base declares is selected"
          (fn []
            (k/box e ["remove" (str ws "/infrastructure/outside/build.sexp")])
            (affected e c base ["--product" "outside"] "affected outside:main\n" "removed"))))
      (step log "unknown"
        (k/with-row "unknown: status 1; a graph error; no request"
          (fn []
            (let [{:keys [run requests]} (k/build e c "unknown" ["--product" "unknown"] [] k/build-timeout-ms)]
              (status run 1 "unknown")
              (is (= "graph" (k/error-code run)) "unknown: a graph error")
              (is (empty? requests) "unknown: no request"))))))))

(def problems
  [["unexported" :edge "dependency kit-lib:core is not exported"]
   ["private" :exact "error graph kit-tool:main: dependency kit-lib:secret is not exported"]
   ["outside-product" :exact "error graph outside:main: dependency kit-lib:sibling has product visibility (kit, not outside)"]
   ["unknown-project" :exact "error graph kit-tool:main: unknown project missing in missing:core"]
   ["unknown-target" :exact "error graph kit-tool:main: unknown target kit-lib:missing"]
   ["unknown-export-target" :located ["evaluation-invalid" :last 44
                                     "missing is marked as a target but its value is not a target value named missing"]]
   ["duplicate-project" :prefix "error graph duplicate project kit-lib at "]
   ["duplicate-export" :located ["evaluation-syntax" :core 31 "duplicate metadata key: :export"]]
   ["duplicate-target" :located ["evaluation-analysis" :last 31 "core is already defined in this namespace"]]
   ["transitive-private" :edge "dependency kit-lib:secret is not exported"]
   ["transitive-product" :exact "error graph outside:main: dependency kit-lib:sibling has product visibility (kit, not outside)"]
   ["split-product" :prefix "error graph product kit spans layers: "]
   ["higher-layer" :exact "error graph outside:main: dependency kit-lib:core is in a higher layer (applications/kit-lib)"]
   ["wrong-directory" :exact "error graph foundation/wrong/build.sexp: project kit-lib must be at <layer>/kit-lib"]
   ["wrong-depth" :exact "error graph kit-lib/build.sexp: project kit-lib must be at <layer>/kit-lib"]
   ["unknown-layer" :exact "error graph packages/kit-lib/build.sexp: project kit-lib must be at <layer>/kit-lib"]])

(defn- mutate [e c problem lib original]
  (let [ws (get c :ws)
        project (str ws "/foundation/kit-lib")
        consumer (str ws "/foundation/kit-tool/build.sexp")
        external (str ws "/infrastructure/outside/build.sexp")
        relink (fn [path label] (edit e path (source e c path) "kit-lib:core" label))
        forward (fn [label] (edit e lib original core-line
                                 (replace-first core-line "[]" (str "[\"" label "\"]"))))]
    (case problem
      "unexported" (edit e lib original "^{:export :public} core " "core ")
      "private" (relink consumer "kit-lib:secret")
      "outside-product" (relink external "kit-lib:sibling")
      "unknown-project" (relink consumer "missing:core")
      "unknown-target" (relink consumer "kit-lib:missing")
      "unknown-export-target" (k/box e ["append" lib invalid-target "1"])
      "duplicate-project" (do (k/box e ["mkdir" (str ws "/system")])
                              (k/box e ["copy" project (str ws "/system/kit-lib")]))
      "duplicate-export" (edit e lib original "^{:export :public} core " "^{:export :public} ^{:export :product} core ")
      "duplicate-target" (k/box e ["append" lib (str core-line "\n") "1"])
      "transitive-private" (forward "kit-lib:secret")
      "transitive-product" (forward "kit-lib:sibling")
      "split-product" (k/box e ["rename" project (str ws "/infrastructure/kit-lib")])
      "higher-layer" (move-kit e ws "applications")
      "wrong-directory" (k/box e ["rename" project (str ws "/foundation/wrong")])
      "wrong-depth" (k/box e ["rename" project (str ws "/kit-lib")])
      "unknown-layer" (do (k/box e ["mkdir" (str ws "/packages")])
                          (k/box e ["rename" project (str ws "/packages/kit-lib")])))))

(defn- located [lib original [code position column message]]
  (let [lines (split-lines original)
        line (if (= position :last)
               (inc (count lines))
               (some (fn [[index text]] (when (= core-line text) (inc index)))
                     (map-indexed vector lines)))]
    (is (some? line) "the fixture has a line defining core")
    (str "error " code " " lib ":" line ":" column ": " message)))

(defn- diagnostic-matches? [line shape expected]
  (case shape
    :exact (= expected line)
    :prefix (starts-with? line expected)
    :edge (let [[owner message] (split line ": " 2)]
            (and (contains? #{(str "error graph " tool) (str "error graph " outside)} owner)
                 (= expected message)))))

(defn- reject [e problem shape expected]
  (let [c (setup e (str "products-" problem))
        lib (str (get c :ws) "/foundation/kit-lib/build.sexp")
        original (source e c lib)
        _ (mutate e c problem lib original)
        {:keys [run requests]} (k/build e c "rejected" kit [] k/build-timeout-ms)
        line (k/diagnostic run)
        [shape expected] (if (= shape :located) [:exact (located lib original expected)] [shape expected])]
    (status run 1 problem)
    (is (diagnostic-matches? line shape expected)
        (str problem ": the diagnostic is " expected "; observed " line))
    (is (empty? requests) (str problem ": no request"))
    [problem line]))

(deftest refused [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [diagnostics
          (into {} (for [[problem shape expected] problems]
                     (step log problem
                       (k/with-row (str problem ": status 1, the diagnostic of the row, and no request")
                         (fn [] (reject e problem shape expected))))))]
      (is (= 16 (count diagnostics)) "refused: sixteen distinct problems were checked")
      (step log "control"
        (is (not (diagnostic-matches? (get diagnostics "private") :edge (last (first problems))))
            "control: the match of the row unexported does not take the diagnostic of private")))))
