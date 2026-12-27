(ns build.case.read-only-toolchains
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["sexp-lang:eval" "content-addressed-store-testkit:tool"])

; The cold build includes running the evaluator's corpus and limit checks after both links.
(def cold-build-ms 600000)

(deftest read-only-toolchains [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/pinned-toolchains e (k/start-case e "read-only-toolchains") ["rust" "ocaml"])
          probe (str (k/pinned-root e) "/probe")]
      (step log "read-only"
        (is (not (k/present? e probe)) "read-only: the probe would be a new file")
        (let [run (t/run e (assoc t/plain-fields :arguments ["box/box" "write" probe "x"])
                         operation-timeout-ms)]
          (when (= 0 (get run :exit))
            (k/box e ["remove" probe]))
          (is (= 1 (get run :exit)) (str "read-only: status 1: " (get run :stderr)))
          (is (= (str "box: write " probe ": Read-only file system\n") (get run :stderr))
              "read-only: Read-only file system: the environment shows the root so")))
      (k/create-store e c)
      (step log "cold"
        (let [run (get (k/build e c "cold" [] labels cold-build-ms) :run)]
          (is (= 0 (get run :exit)) (str "cold: status 0: " (get run :stderr)))
          (is (some? (k/key-of run "executed" "sexp-lang:eval" "link"))
              "cold: the link of sexp-lang:eval executed: an OCaml link with a root that cannot be written")
          (is (some? (k/key-of run "executed" "content-addressed-store-testkit:tool" "compile"))
              "cold: the compilation of content-addressed-store-testkit:tool executed: a Rust link with a root that cannot be written"))))))
