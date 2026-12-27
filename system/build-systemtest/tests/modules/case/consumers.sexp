(ns build.case.consumers
  (:require [build.cases :refer [action-environment box engine listing relative root start-case]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

; The one project that the case adds to the copy: its first form and one public target.
(def high-project
  (str "(ns build {:project \"high\" :product \"high\"}\n"
       "  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))\n"
       "(deftarget ^{:export :public} top\n"
       "  (files {:kind :data :role \"high\" :srcs [\"top.txt\"]}))\n"))

; The workspace is repo/ and there is no toolchain: the configuration names no toolchain root, which
; write-config of build.cases always does.
(defn write-configuration [e c]
  (box e ["write" (get c :config)
          (str "build-engine-config 3\n"
               "eval-time-limit-ms 60000\n"
               "eval-memory-limit-bytes 1073741824\n"
               "eval-depth-limit 10000\n"
               "language-library foundation/sexp-lang\n"
               "environment PATH " (get (action-environment e c) "PATH") "\n"
               "environment LC_ALL C\n")]))

(defn- report-path [c tag] (str (get c :dir) "/" tag ".report"))
(defn- trace-path [c tag] (str (get c :traces) "/" tag ".trace"))

(defn artifacts
  "The result of artifacts for one label with these options of the consumer."
  [e c workspace tag consumers label]
  (engine e c (into (into ["artifacts" "--config" (get c :config) "--workspace" workspace
                           "--store" (get c :store) "--index" (get c :index)
                           "--scratch" (get c :scratch) "--trace" (trace-path c tag)]
                          consumers)
                    ["--emit" (report-path c tag) label])
          operation-timeout-ms))

(defn- requests [e c tag]
  (let [trace (try (t/read-file e (relative c (trace-path c tag)) operation-timeout-ms)
                   (catch :test/no-file _ ""))]
    (filterv (fn [line] (starts-with? line "request ")) (split-lines trace))))

(defn refused
  "Asserts a refusal: status, the first line of standard error, no request and no report. row is the
  words of the row of docs/cases.md."
  [e c run tag status line row]
  (is (= status (get run :exit)) (str row ": status " status ": " (get run :stderr)))
  (is (= line (first (split-lines (get run :stderr)))) (str row ": the line " line))
  (is (= [] (requests e c tag)) (str row ": no request"))
  (is (= [[(report-path c tag) "absent"]] (listing e [(report-path c tag)])) (str row ": no report")))

(deftest consumers [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "consumers")
          workspace (str (root e) "/repo")
          high (str workspace "/infrastructure/high")
          ask (fn [tag consumers label status line row]
                (refused e c (artifacts e c workspace tag consumers label) tag status line row))]
      (box e ["mkdir" high])
      (box e ["write" (str high "/build.sexp") high-project])
      (box e ["write" (str high "/top.txt") "top\n"])
      (write-configuration e c)
      (step log "consumer-higher-layer"
        (ask "row1" ["--consumer" "sexp-lang"] "test-cli:runner" 1
             "error graph consumer sexp-lang: dependency test-cli:runner is in a higher layer (system/test-cli)"
             "--consumer sexp-lang, test-cli:runner: a project depends on nothing above it"))
      (step log "system-higher-layer"
        (ask "row2" ["--system-consumer" "sexp-lang"] "high:top" 1
             "error graph consumer sexp-lang: dependency high:top is in a higher layer (infrastructure/high)"
             "--system-consumer sexp-lang, high:top: a test file of foundation reaches system, and nothing above"))
      (step log "system-product"
        (ask "row3" ["--system-consumer" "sexp-lang"] "content-addressed-store:lib" 1
             "error graph consumer sexp-lang: dependency content-addressed-store:lib has product visibility (content-addressed-store, not sexp-lang)"
             "--system-consumer sexp-lang, content-addressed-store:lib: has product visibility"))
      (step log "system-private"
        (ask "row4" ["--system-consumer" "sexp-lang"] "content-addressed-store:test" 1
             "error graph consumer sexp-lang: dependency content-addressed-store:test is not exported"
             "--system-consumer sexp-lang, content-addressed-store:test: is not exported"))
      (step log "system-unknown"
        (ask "row5" ["--system-consumer" "nothing"] "test-cli:runner" 1
             "error graph unknown consumer project nothing"
             "--system-consumer nothing, test-cli:runner: unknown consumer project"))
      (step log "outside-product"
        (ask "row6" ["--outside-consumer" "bootstrap"] "content-addressed-store:lib" 1
             "error graph consumer bootstrap: dependency content-addressed-store:lib has product visibility (content-addressed-store)"
             "--outside-consumer bootstrap, content-addressed-store:lib: has product visibility"))
      (step log "outside-higher-layer"
        (ask "row7" ["--outside-consumer" "bootstrap"] "high:top" 1
             "error graph consumer bootstrap: dependency high:top is in a higher layer (infrastructure/high)"
             "--outside-consumer bootstrap, high:top: is in a higher layer"))
      (step log "outside-is-a-project"
        (ask "row8" ["--outside-consumer" "sexp-lang"] "test-cli:runner" 1
             "error graph outside consumer sexp-lang is a project"
             "--outside-consumer sexp-lang, test-cli:runner: outside consumer sexp-lang is a project"))
      (step log "no-consumer"
        (ask "row9-none" [] "test-cli:runner" 2 "error usage one consumer is required"
             "none, test-cli:runner: error usage, and one consumer is required"))
      (step log "two-consumers"
        (ask "row9-two" ["--consumer" "sexp-lang" "--system-consumer" "sexp-lang"] "test-cli:runner" 2
             "error usage one consumer is required"
             "--consumer sexp-lang --system-consumer sexp-lang, test-cli:runner: error usage, and one consumer is required")))))
