(ns build.case.hidden-runs
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [includes? split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def hidden-row "hidden: what is left of the run is the first engine alone")
(def evaluated-row "evaluated: status 0; a bundle that is not empty")
(def planned-row "planned: a plan without the toolchains is the known answer")
(def bundle-row "from-bundle: the standard output of planned; the two directories of actions are the same tree")
(def action-file "vectors/lib/compile.action")

; This path is part of the committed vector's policy. Planning creates nothing there.
(def vector-scratch "/homelab-action-vector-scratch")

(defn- known-answer [e]
  (let [tsv (t/read-file e "repo/system/build-engine/tests/vectors/expected.tsv" operation-timeout-ms)
        matches (for [line (split-lines tsv)
                      :let [fields (split line "\t" -1)]
                      :when (= ["base" "vectors:lib" "compile"] (vec (take 3 fields)))]
                  fields)]
    (is (and (= 1 (count matches)) (= 5 (count (first matches)))) planned-row)
    (drop 3 (first matches))))

(defn- plan [e c tag options row]
  (let [p (k/plan e (assoc c :scratch vector-scratch) tag options ["vectors:lib"] operation-timeout-ms)]
    (is (= 0 (get-in p [:run :exit])) (str row ": status 0: " (get-in p [:run :stderr])))
    p))

(deftest hidden-runs [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [seed (step log "hidden"
                 (k/with-row hidden-row
                   (fn []
                     (let [root (k/pinned-root e)
                           engine (str root "/build-engine")
                           seed (str engine "/hlab-build")
                           entries (k/listing e [root])
                           by-path (into {} entries)
                           required (map (fn [leaf] (str root "/" leaf))
                                         ["build-engine" "zig" "rust" "ocaml" "glibc-runtime"])]
                       (is (and (= "directory" (get by-path root))
                                (every? (fn [path] (= "directory" (get by-path path))) required)
                                (contains? by-path seed)
                                (every? (fn [[path kind]]
                                          (or (= path root) (= path engine)
                                              (starts-with? path (str engine "/"))
                                              (and (not (includes? (subs path (inc (count root))) "/"))
                                                   (contains? #{"directory" "file plain 0" "file executable 0"} kind))))
                                        entries))
                           hidden-row)
                       seed))))
          [c bundle]
          (step log "evaluated"
            (k/with-row evaluated-row
              (fn []
                (let [c (k/vector-workspace e (k/start-case e "hidden-runs"))
                      bundle (str (get c :dir) "/hidden.bundle")
                      run (k/engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws)
                                         "--emit" bundle] operation-timeout-ms)
                      [kind _ size] (split (second (first (k/listing e [bundle]))) " ")]
                  (is (= 0 (get run :exit)) (str evaluated-row ": " (get run :stderr)))
                  (is (and (= "file" kind) (pos? (parse-number size))) evaluated-row)
                  [c bundle]))))
          original
          (step log "planned"
            (k/with-row planned-row
              (fn []
                (let [[bytes key] (known-answer e)
                      oracle (str (get c :dir) "/expected.action")
                      p (plan e c "hidden" [] planned-row)
                      path (str (get p :actions) "/" action-file)]
                  (k/box e ["write-bytes" oracle bytes])
                  (is (= (str "action vectors:lib compile " key "\n") (get-in p [:run :stdout])) planned-row)
                  (is (k/same-bytes? e path oracle) (str planned-row ": compile.action has the bytes of its row"))
                  p))))
          actions (get original :actions)
          from-bundle
          (step log "from-bundle"
            (k/with-row bundle-row
              (fn []
                (let [p (plan e c "bundle" ["--declarations" bundle] bundle-row)
                      other (get p :actions)]
                  (is (= (get-in original [:run :stdout]) (get-in p [:run :stdout])) bundle-row)
                  (is (= "same\n" (get (k/box e ["same-tree" actions other]) :stdout)) bundle-row)
                  other))))]
      (let [workspace-options ["--config" (get c :config) "--workspace" (get c :ws)]
            seed-bundle (str (get c :dir) "/seed.bundle")
            seed-actions (str (get c :dir) "/seed.actions")]
        (step log "seed-evaluated"
          (k/with-row "seed-evaluated"
            (fn []
              (is (starts-with? (get (into {} (k/listing e [seed])) seed) "file executable ")
                  "seed-evaluated")
              (let [args (into (into [seed "evaluate"] workspace-options) ["--emit" seed-bundle])
                    run (t/run e (assoc t/plain-fields :arguments args) operation-timeout-ms)]
                (is (= 0 (get run :exit)) "seed-evaluated")
                (is (k/same-bytes? e bundle seed-bundle) "seed-evaluated")))))
        (step log "seed-planned"
          (k/with-row "seed-planned"
            (fn []
              (let [args (into (into [seed "plan"] workspace-options)
                               ["--scratch" vector-scratch "--emit-actions" seed-actions "vectors:lib"])
                    run (t/run e (assoc t/plain-fields :arguments args) operation-timeout-ms)]
                (is (= 0 (get run :exit)) "seed-planned")
                (is (= (get-in original [:run :stdout]) (get run :stdout)) "seed-planned")
                (is (= "same\n" (get (k/box e ["same-tree" actions seed-actions]) :stdout))
                    "seed-planned"))))))
      (step log "control"
        (k/with-row "control: same-bytes? of the action and of the bundle says no"
          (fn []
            (is (not (k/same-bytes? e (str actions "/" action-file) bundle))
                "control: same-bytes? of the action and of the bundle says no")
            (k/box e ["append-bytes" (str from-bundle "/" action-file) "00" "1"])
            (is (= (str "differ: " action-file "\n")
                   (get (k/box e ["same-tree" actions from-bundle]) :stdout))
                "control: same-tree detects a changed action")))))))
