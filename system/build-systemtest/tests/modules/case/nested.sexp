(ns build.case.nested
  (:require [build.cases :refer [add-fixture box engine inspector key-of listing stand-in-toolchain
                                 start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def refusal "error graph foundation/p/lib/sub/build.sexp: project sub must be at <layer>/sub")

(defn evaluate [e c bundle]
  (engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws) "--emit" bundle]
          operation-timeout-ms))

(defn plan [e c actions]
  (engine e c ["plan" "--config" (get c :config) "--workspace" (get c :ws)
               "--scratch" (get c :scratch) "--emit-actions" actions "p:lib"]
          operation-timeout-ms))

(deftest nested [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "nested")
          head (str (get c :dir) "/head")
          before-bundle (str (get c :dir) "/before.bundle")
          after-bundle (str (get c :dir) "/after.bundle")]
      (add-fixture e c "nested/base")
      (stand-in-toolchain e c [])
      (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                         :namespaces :fixture :toolchain-root (get c :toolchain)})
      (box e ["copy" (get c :ws) head])
      (add-fixture e (assoc c :ws head) "nested/head-overlay")
      (step log "nested-project"
        (let [run (engine e c ["affected" "--config" (get c :config) "--base" (get c :ws)
                               "--head" head]
                          operation-timeout-ms)]
          (is (= 1 (get run :exit))
              (str "nested-project: affected has status 1: " (get run :stderr)))
          (is (some (fn [line] (= refusal line)) (split-lines (get run :stderr)))
              (str "nested-project: the line `" refusal "`: " (get run :stderr)))))
      (let [key-before
            (step log "before"
              (let [evaluated (evaluate e c before-bundle)
                    planned (plan e c (str (get c :dir) "/p1.actions"))
                    key (key-of planned "action" "p:lib" "compile")]
                (is (= 0 (get evaluated :exit))
                    (str "before: the workspace is evaluated: " (get evaluated :stderr)))
                (is (= 0 (get planned :exit))
                    (str "before: p:lib is planned: " (get planned :stderr)))
                (is (some? key) "before: the key of p:lib")
                key))]
        (step log "after"
          (box e ["write" (str (get c :ws) "/foundation/p/lib/added.rs")
                  "pub const ADDED: u32 = 2;\n"])
          (let [evaluated (evaluate e c after-bundle)
                planned (plan e c (str (get c :dir) "/p2.actions"))
                key (key-of planned "action" "p:lib" "compile")]
            (is (= 0 (get evaluated :exit))
                (str "after: the workspace is evaluated: " (get evaluated :stderr)))
            (is (= 0 (get planned :exit))
                (str "after: p:lib is planned: " (get planned :stderr)))
            (is (some? key) "after: the plan has its action")
            (is (= "same\n" (get (inspector e ["same" before-bundle after-bundle]) :stdout))
                "after: the same bundle: a glob is declared as a pattern")
            (is (not= key-before key)
                "after: another key: a glob is resolved when planned"))))
      (is (= [[(get c :launches) "absent"]] (listing e [(get c :launches)]))
          "nothing started the launcher"))))
