(ns build.case.limits
  (:require [build.cases :refer [box build build-timeout-ms create-store diagnostic engine
                                 error-code inspector listing stand-in-toolchain start-case
                                 write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

; The project bad: the target x on lines 3 to 5 and, on line 6, the form of the test.
(defn- build-file [form]
  (str "(ns build {:project \"bad\" :product \"bad\"}\n"
       "  (:require [build.core :refer [deftarget glob]] [build.rust :refer [rust-staticlib]]))\n"
       "(deftarget x\n"
       "  (rust-staticlib {:edition \"2024\" :optimize \"0\" :crate \"bad_x\"\n"
       "                  :flags [] :features [] :cfgs [] :root \"x.rs\" :srcs [\"x.rs\"] :links []}))\n"
       form "\n"))

(defn- manifest [c] (str (get c :ws) "/foundation/bad/build.sexp"))

(defn- start-bad [e name form]
  (let [c (start-case e name)
        project (str (get c :ws) "/foundation/bad")]
    (stand-in-toolchain e c [])
    (box e ["mkdir" project])
    (box e ["write" (manifest c) (build-file form)])
    (box e ["write" (str project "/x.rs") "pub fn x() {}\n"])
    (create-store e c)
    c))

(defn- configure [e c time-ms memory-bytes]
  (write-config e c {:time-ms time-ms :memory-bytes memory-bytes :depth 10000
                     :namespaces :fixture :toolchain-root (get c :toolchain)}))

(defn- evaluate [e c bundle]
  (engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws) "--emit" bundle]
          build-timeout-ms))

(defn- evaluation-fails
  "Holds the build of bad:x and the evaluation to failing with the code, and gives the result of the
  build."
  [e c tag code row]
  (let [b (build e c tag [] ["bad:x"] build-timeout-ms)
        run (get b :run)
        bundle (str (get c :dir) "/" tag ".bundle")
        evaluated (evaluate e c bundle)]
    (is (= 1 (get run :exit))
        (str row " (" tag "): build bad:x exits with status 1: " (get run :stderr)))
    (is (= code (error-code run))
        (str row " (" tag "): the diagnostic of the build has the code " code ": " (get run :stderr)))
    (is (= [] (get b :requests)) (str row " (" tag "): the build makes no request"))
    (is (= 1 (get evaluated :exit))
        (str row " (" tag "): evaluate exits with status 1: " (get evaluated :stderr)))
    (is (= code (error-code evaluated))
        (str row " (" tag "): evaluate has the code " code ": " (get evaluated :stderr)))
    (is (= [[bundle "absent"]] (listing e [bundle]))
        (str row " (" tag "): the file that evaluate was to emit is absent"))
    run))

(defn- nothing-launched [e c]
  (is (= [[(get c :launches) "absent"]] (listing e [(get c :launches)]))
      "no compiler is started: nothing started the launcher"))

(deftest missing-limit [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-bad e "missing-limit" "")]
      (step log "time"
        (configure e c nil 1073741824)
        (let [run (evaluation-fails e c "no-time" "evaluation-limit-missing"
                                    "a configuration without its time limit: evaluation fails with evaluation-limit-missing")]
          (is (= "error evaluation-limit-missing configuration requires every evaluation limit"
                 (diagnostic run))
              "for the first, the diagnostic of the build is `error evaluation-limit-missing configuration requires every evaluation limit`: no place in a build file")))
      (step log "memory"
        (configure e c 60000 nil)
        (evaluation-fails e c "no-memory" "evaluation-limit-missing"
                          "a configuration without its memory limit: evaluation fails with evaluation-limit-missing"))
      (nothing-launched e c))))

(deftest time [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-bad e "time" "(loop* [n 0] (recur (+ n 1)))")]
      (configure e c 1000 1073741824)
      (let [run (evaluation-fails e c "time" "evaluation-time-limit"
                                  "evaluation fails with evaluation-time-limit")
            line (str "error evaluation-time-limit " (manifest c)
                      ": evaluation exceeded its time limit")]
        (is (contains? (into #{} (split-lines (get run :stderr))) line)
            (str "standard error of the build has the line `" line "`: " (get run :stderr))))
      (nothing-launched e c))))

(deftest memory [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-bad e "memory" "(loop* [text \"x\"] (recur (str text text)))")]
      (configure e c 600000 134217728)
      (evaluation-fails e c "memory" "evaluation-memory-limit"
                        "evaluation fails with evaluation-memory-limit")
      (nothing-launched e c))))

(deftest source-size [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-bad e "source-size" "")
          small (str (get c :dir) "/small.bundle")
          large (str (get c :dir) "/large.bundle")]
      (step log "small"
        (configure e c 60000 1073741824)
        (let [run (evaluate e c small)]
          (is (= 0 (get run :exit))
              (str "status 0 first: evaluate to small.bundle: " (get run :stderr)))))
      (step log "comment"
        (box e ["append" (manifest c) ";x" "1"])
        (box e ["append" (manifest c) "x" "3145727"])
        (box e ["append" (manifest c) "\n" "1"]))
      (step log "bounded"
        (configure e c 60000 1048576)
        (evaluation-fails e c "oversized" "evaluation-memory-limit"
                          "evaluation fails with evaluation-memory-limit: reading the source counts"))
      (step log "larger"
        (configure e c 60000 67108864)
        (let [run (evaluate e c large)]
          (is (= 0 (get run :exit))
              (str "then status 0 with a memory limit of 67,108,864: " (get run :stderr)))
          (is (= "same\n" (get (inspector e ["same" small large]) :stdout))
              "then the bytes of small.bundle")))
      (nothing-launched e c))))
