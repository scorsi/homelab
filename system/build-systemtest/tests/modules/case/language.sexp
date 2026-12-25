(ns build.case.language
  (:require [build.cases :refer [box build build-timeout-ms create-store diagnostic engine
                                 error-code listing stand-in-toolchain start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def namespace-form "(ns build {:project \"bad\" :product \"bad\"}\n")
(def require-form
  "  (:require [build.core :refer [deftarget glob]] [build.rust :refer [rust-staticlib]]))\n")
(def crate " :crate \"bad_x\"")

; The project bad: the lines 1 and 2, the target x on lines 3 to 5 and, on line 6, the form of the
; test.
(defn- build-file [header crate-field form]
  (str header
       "(deftarget x\n"
       "  (rust-staticlib {:edition \"2024\" :optimize \"0\"" crate-field "\n"
       "                  :flags [] :features [] :cfgs [] :root \"x.rs\" :srcs [\"x.rs\"] :links []}))\n"
       form "\n"))

(def usual-header (str namespace-form require-form))

(defn- manifest [c] (str (get c :ws) "/foundation/bad/build.sexp"))

(defn- evaluate [e c bundle]
  (engine e c ["evaluate" "--config" (get c :config) "--workspace" (get c :ws) "--emit" bundle]
          build-timeout-ms))

(defn- evaluation-fails
  "Makes the case of that name with the build file, holds the build of bad:x and the evaluation to
  failing with the code, and gives the map of the case, :build and :evaluate, both results."
  [e name text code row]
  (let [c (start-case e name)
        project (str (get c :ws) "/foundation/bad")
        bundle (str (get c :dir) "/b.bundle")]
    (stand-in-toolchain e c [])
    (box e ["mkdir" project])
    (box e ["write" (manifest c) text])
    (box e ["write" (str project "/x.rs") "pub fn x() {}\n"])
    (create-store e c)
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (let [b (build e c "b" [] ["bad:x"] build-timeout-ms)
          run (get b :run)
          evaluated (evaluate e c bundle)]
      (is (= 1 (get run :exit))
          (str row ": build bad:x exits with status 1 (" name "): " (get run :stderr)))
      (is (= code (error-code run))
          (str row ": the diagnostic of the build has the code (" name "): " (get run :stderr)))
      (is (= [] (get b :requests)) (str row ": the build makes no request (" name ")"))
      (is (= 1 (get evaluated :exit))
          (str row ": evaluate exits with status 1 (" name "): " (get evaluated :stderr)))
      (is (= code (error-code evaluated))
          (str row ": evaluate has the code (" name "): " (get evaluated :stderr)))
      (is (= [[bundle "absent"]] (listing e [bundle]))
          (str row ": the file that evaluate was to emit is absent (" name ")"))
      (is (= [[(get c :launches) "absent"]] (listing e [(get c :launches)]))
          (str row ": nothing started the launcher (" name ")"))
      {:case c :build run :evaluate evaluated})))

(defn- both-diagnostics
  "Holds the diagnostic of the build and that of evaluate to being the line."
  [failed line row]
  (is (= line (diagnostic (get failed :build)))
      (str row ": the diagnostic of the build is `" line "`"))
  (is (= line (diagnostic (get failed :evaluate)))
      (str row ": the diagnostic of evaluate is `" line "`")))

(deftest prohibited [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[name form message]
          [["require" "(require system)"
            "require is not supported: code is loaded only by the ns form"]
           ["open-input-file" "(open-input-file \"x.rs\")" "unresolved symbol: open-input-file"]
           ["current-seconds" "(current-seconds)" "unresolved symbol: current-seconds"]
           ["eval" "(eval (quote (+ 1 2)))"
            "eval is not supported: code is loaded only by the ns form"]]]
      (step log name
        (let [row (str form ": evaluation fails with evaluation-analysis")
              failed (evaluation-fails e (str "prohibited-" name)
                                       (build-file usual-header crate form)
                                       "evaluation-analysis" row)]
          (both-diagnostics failed
                            (str "error evaluation-analysis " (manifest (get failed :case))
                                 ":6:2: " message)
                            row))))))

(deftest glob-iteration [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[name form] [["count" "(count (glob \"*.rs\"))"]
                       ["map" "(map (fn [p] p) (glob \"*.rs\"))"]]]
      (step log name
        (evaluation-fails e (str "glob-iteration-" name) (build-file usual-header crate form)
                          "evaluation-runtime"
                          (str form ": evaluation fails with evaluation-runtime"))))))

(deftest reader-extension [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "#reader base (+ 1 2): evaluation fails with evaluation-syntax"
          failed (evaluation-fails e "reader-extension"
                                   (build-file usual-header crate "#reader base (+ 1 2)")
                                   "evaluation-syntax" row)]
      (both-diagnostics failed
                        (str "error evaluation-syntax " (manifest (get failed :case))
                             ":6:1: tagged literals are not supported: #reader")
                        row))))

(deftest first-form [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "lines 1 and 2 become (ns other ...): evaluation fails with evaluation-invalid"
          header "(ns other {:project \"bad\" :product \"bad\"})\n"
          failed (evaluation-fails e "first-form" (build-file header crate "")
                                   "evaluation-invalid" row)]
      (both-diagnostics failed
                        (str "error evaluation-invalid " (manifest (get failed :case))
                             ":1:1: a build file starts with (ns build {:project \"NAME\" :product \"NAME\"} ...)")
                        row))))

(deftest missing-field [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row " :crate \"bad_x\" is taken out: evaluation fails with evaluation-invalid"
          failed (evaluation-fails e "missing-field" (build-file usual-header "" "")
                                   "evaluation-invalid" row)]
      (both-diagnostics failed
                        (str "error evaluation-invalid " (manifest (get failed :case))
                             ":4:3: rust-staticlib: missing field :crate")
                        row))))
