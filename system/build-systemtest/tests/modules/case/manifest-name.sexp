(ns build.case.manifest-name
  (:require [build.cases :refer [box engine inspector key-of listing stand-in-toolchain start-case
                                 write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

; A build file whose one target has the build file itself, under the name BUILD, as its source.
(def build-file
  (str "(ns build {:project \"p\" :product \"p\"}\n"
       "  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-library]]))\n"
       "(deftarget old\n"
       "  (rust-library {:edition \"2024\" :optimize \"0\" :crate \"l_old\" :flags []\n"
       "                 :features [] :cfgs [] :root \"BUILD\" :srcs [\"BUILD\"] :links []}))\n"))

(defn evaluate [e c bundle]
  (engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws) "--emit" bundle]
          operation-timeout-ms))

(deftest manifest-name [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "manifest-name")
          project (str (get c :ws) "/foundation/p")
          empty-bundle (str (get c :dir) "/empty.bundle")
          planted-bundle (str (get c :dir) "/planted.bundle")]
      (stand-in-toolchain e c [])
      (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                         :namespaces :fixture :toolchain-root (get c :toolchain)})
      (step log "empty"
        (let [run (evaluate e c empty-bundle)]
          (is (= 0 (get run :exit)) (str "an empty workspace is evaluated: " (get run :stderr)))))
      (step log "build-alone"
        (box e ["mkdir" project])
        (box e ["write" (str project "/BUILD") build-file])
        (let [run (evaluate e c planted-bundle)]
          (is (= 0 (get run :exit))
              (str "a workspace with BUILD alone is evaluated: " (get run :stderr)))
          (is (= "same\n" (get (inspector e ["same" empty-bundle planted-bundle]) :stdout))
              "BUILD alone adds no project")))
      (step log "selected"
        (box e ["copy" (str project "/BUILD") (str project "/build.sexp")])
        (let [run (engine e c ["plan" "--config" (get c :config) "--workspace" (get c :ws)
                               "--scratch" (get c :scratch)
                               "--emit-actions" (str (get c :dir) "/p1.actions") "p:old"]
                          operation-timeout-ms)]
          (is (= 0 (get run :exit)) (str "BUILD is selected as an input: " (get run :stderr)))
          (is (some? (key-of run "action" "p:old" "compile"))
              "the plan has an action for the target whose source is BUILD")))
      (is (= [[(get c :launches) "absent"]] (listing e [(get c :launches)]))
          "nothing started the launcher"))))
