(ns build.case.neighbours
  (:require [build.cases :refer [box engine inspector listing root stand-in-toolchain start-case
                                 write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

; The first form of another project, which the engine must not read.
(def other-project "(ns build {:project \"other\" :product \"other\"})\n")

; The workspace of this case is repo/ itself, not the ws/ of the case.
(defn evaluate [e c workspace bundle]
  (engine e c ["evaluate" "--config" (get c :config) "--workspace" workspace "--emit" bundle]
          operation-timeout-ms))

(deftest neighbours [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "neighbours")
          workspace (str (root e) "/repo")
          store-project (str workspace "/foundation/content-addressed-store")
          build-file (str store-project "/build.sexp")
          outside (str (get c :dir) "/outside")
          clean-bundle (str (get c :dir) "/clean.bundle")
          planted-bundle (str (get c :dir) "/planted.bundle")
          comment-bundle (str (get c :dir) "/comment.bundle")]
      ; The catalog of the stand-in goes to the ws/ of the case: repo/ keeps its own.
      (stand-in-toolchain e c [])
      (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                         :namespaces :workspace :toolchain-root (get c :toolchain)})
      (step log "clean"
        (let [run (evaluate e c workspace clean-bundle)]
          (is (= 0 (get run :exit))
              (str "clean: the workspace is evaluated, status 0: " (get run :stderr)))))
      (step log "planted"
        (box e ["write" (str store-project "/build.sexp.orig") other-project])
        (box e ["write" (str store-project "/build.sexp~") other-project])
        (box e ["mkdir" (str store-project "/cache") (str store-project "/.git/build.sexp")
                outside (str workspace "/mixed") (str workspace "/upper")])
        (box e ["write" (str store-project "/cache/build.sexp.bin") "not a build file"])
        (for [copy [(str store-project "/BUILD") (str store-project "/Build.sexp")
                    (str workspace "/mixed/Build.sexp") (str workspace "/upper/BUILD.SEXP")
                    (str outside "/build.sexp")]]
          (box e ["copy" build-file copy]))
        (box e ["link" outside (str store-project "/linked-directory")])
        (let [run (evaluate e c workspace planted-bundle)]
          (is (= 0 (get run :exit))
              (str "planted: the workspace is evaluated, status 0: " (get run :stderr)))
          (is (= "same\n" (get (inspector e ["same" clean-bundle planted-bundle]) :stdout))
              "planted: the bundle has the bytes of clean.bundle: nothing found beside a build file is read")))
      (step log "comment"
        (let [text (t/read-file e "repo/foundation/content-addressed-store/build.sexp"
                                operation-timeout-ms)
              [first-line others] (split text "\n" 2)]
          (is (string? others) "comment: the build file has a second line to move")
          (box e ["write" build-file
                  (str first-line "\n; a comment shifts the source locations\n" others)]))
        (let [run (evaluate e c workspace comment-bundle)]
          (is (= 0 (get run :exit))
              (str "comment: the workspace is evaluated, status 0: " (get run :stderr)))
          (is (= "same\n" (get (inspector e ["same" clean-bundle comment-bundle]) :stdout))
              "comment: the same bytes: a place in the source is no part of a declaration")))
      (is (= [[(get c :launches) "absent"]] (listing e [(get c :launches)]))
          "nothing started the launcher"))))
