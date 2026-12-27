(ns build.case.write-paths
  (:require [build.cases :refer [add-fixture box build build-timeout-ms create-store engine
                                 keep-tree kept? listing stand-in-toolchain start-case together
                                 write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(defn- prepare [e name]
  (let [c (start-case e name)]
    (add-fixture e c "producer")
    (stand-in-toolchain e c [])
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    c))

; A layout keeps every writable path in P, even when it overrides some of them.
(defn- layout [e c name]
  (let [p (str (get c :dir) "/" name)]
    (box e ["mkdir" (str p "/traces")])
    {:dir p :store (str p "/store") :index (str p "/index") :scratch (str p "/scratch")
     :trace (str p "/traces/build") :output (str p "/out") :ws (get c :ws)}))

(defn- invoke [e c paths command label]
  (let [arguments [command "--config" (get c :config) "--workspace" (get paths :ws)
                   "--store" (get paths :store) "--index" (get paths :index)
                   "--scratch" (get paths :scratch) "--trace" (get paths :trace)]
        output (get paths :output)
        tail (case command
               "build" ["--out" output]
               "artifacts" ["--emit" output "--consumer" "chain"])]
    (engine e c (conj (into arguments tail) label) build-timeout-ms)))

(defn- refusal [e c paths command description text]
  (let [p (get paths :dir)
        _ (keep-tree e p)
        run (invoke e c paths command "chain:other")
        unchanged (kept? e p)]
    (is (= 2 (get run :exit)) (str description ": status 2; stderr: " (get run :stderr)))
    (is (= (str "error usage " text "\n") (get run :stderr))
        (str description ": " text ", one line and nothing else; stderr: " (get run :stderr)))
    (is (= "" (get run :stdout)) (str description ": standard output is empty"))
    (is unchanged
        (str description ": P, kept before the command, is the same after it, "
             "the mode of each of its entries included"))))

(def command-pairs
  [["build" "out" "trace"]
   ["build" "out" "store"]
   ["build" "out" "index"]
   ["build" "trace" "store"]
   ["build" "trace" "index"]
   ["artifacts" "emit" "trace"]
   ["artifacts" "trace" "store"]
   ["artifacts" "trace" "index"]])

(def relations ["equal" "parent" "child" "writer-alias" "protected-alias"])
(def states ["absent" "present"])

(defn- overlaps [writer real protected peer]
  (str "--" writer " " real " overlaps --" protected " " peer))

(defn- emit-is-trace [given]
  (str "--emit " given " is the file of --trace"))

(defn- populate-peer [e c paths protected state parent peer]
  (if (= "present" state)
    (do
      (box e ["mkdir" parent])
      (case protected
        ; Give each present peer a known mode, with no group-read bit to start with.
        "store" (together e [["copy" (get c :store) peer] ["mode" "0700" peer]]
                          operation-timeout-ms)
        "index" (together e [["copy" (get c :store) (get paths :store)]
                             ["copy" (get c :index) peer] ["mode" "0700" peer]]
                          operation-timeout-ms)
        "trace" (do
                  (create-store e paths)
                  (together e [["write" peer "existing trace\n"] ["mode" "0600" peer]]
                            operation-timeout-ms))))
    (when (not= "store" protected)
      (create-store e paths))))

(defn- check-layout [e c command writer protected state relation]
  (let [id (str command "-" writer "-" protected "-" state "-" relation)
        paths (layout e c id)
        p (get paths :dir)
        base (str p "/protected")
        parent (if (= "parent" relation) (str base "/parent") base)
        peer (str parent "/" protected)
        real (case relation
               "parent" parent
               "child" (str peer (if (= ["trace" "index"] [writer protected]) "/format" "/child"))
               peer)
        _ (box e ["mkdir" base])
        _ (populate-peer e c paths protected state parent peer)
        alias (when (contains? #{"writer-alias" "protected-alias"} relation)
                (let [link (str p "/alias")]
                  (if (= "absent" state)
                    (do (box e ["link" "protected" link]) (str link "/" protected))
                    (do (box e ["link" peer link]) link))))
        given-writer (if (= "writer-alias" relation) alias real)
        given-peer (if (= "protected-alias" relation) alias peer)
        paths (assoc paths (keyword protected) given-peer
                           (if (= "trace" writer) :trace :output) given-writer)
        text (if (and (= "emit" writer) (= real peer))
               (emit-is-trace given-writer)
               (overlaps writer real protected peer))
        command-text (if (= "artifacts" command) "artifacts --consumer chain" command)]
    (refusal e c paths command
             (str command-text " --" writer " / --" protected ", " state ", " relation)
             text)))

(deftest refused [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "refused")
          layouts (for [[command writer protected] command-pairs
                        state states
                        relation relations
                        :when (not= ["trace" "present" "child"] [protected state relation])]
                    [command writer protected state relation])]
      (step log "seed"
        (create-store e c)
        (let [run (get (build e c "seed" [] ["chain:gen"] build-timeout-ms) :run)]
          (is (= 0 (get run :exit))
              (str "seed: a build of chain:gen, status 0; stderr: " (get run :stderr)))))
      (is (= 78 (count layouts)) "refused: 78 layouts")
      (for [[command writer protected state relation] layouts]
        (check-layout e c command writer protected state relation)))))

(deftest order [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "order")]
      (step log "emit-equal"
        (let [paths (layout e c "emit-equal")
              p (get paths :dir)
              output (str p "/alias/store/trace")]
          (box e ["link" "." (str p "/alias")])
          (refusal e c (assoc paths :trace (str p "/store/trace") :output output) "artifacts"
                   "artifacts: the trace is P/store/trace; --emit is the same file through a link"
                   (emit-is-trace output))))
      (step log "out-trace"
        (let [paths (layout e c "out-trace")
              store (get paths :store)
              trace (str store "/trace")]
          (refusal e c (assoc paths :output store :trace trace) "build"
                   "--out is P/store; the trace is P/store/trace"
                   (overlaps "out" store "trace" trace))))
      (step log "out-store"
        (let [paths (layout e c "out-store")
              protected (str (get paths :dir) "/protected")
              store (str protected "/store")
              index (str protected "/index")]
          (refusal e c (assoc paths :output protected :store store :index index) "build"
                   "--out is P/protected, which holds the store and the index"
                   (overlaps "out" protected "store" store))))
      (step log "out-index"
        (let [paths (layout e c "out-index")
              index (get paths :index)]
          (refusal e c (assoc paths :output index :trace (str (get paths :store) "/trace")) "build"
                   "--out is P/index, the index itself; the trace is P/store/trace"
                   (overlaps "out" index "index" index))))
      (step log "trace-store"
        (let [paths (layout e c "trace-store")
              protected (str (get paths :dir) "/protected")
              store (str protected "/store")
              index (str protected "/index")]
          (refusal e c (assoc paths :trace protected :store store :index index) "build"
                   "the trace is P/protected, which holds the store and the index"
                   (overlaps "trace" protected "store" store))))
      (step log "trace-index"
        (let [paths (layout e c "trace-index")
              ws (str (get paths :dir) "/ws")
              index (str ws "/index")
              trace (str index "/format")]
          (box e ["copy" (get c :ws) ws])
          (refusal e c (assoc paths :ws ws :index index :trace trace) "build"
                   "the workspace is a copy, P/ws; the index is P/ws/index; the trace is P/ws/index/format"
                   (overlaps "trace" trace "index" index)))))))

(deftest dangling [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "dangling")]
      (for [[option field] [["--out" :output] ["--trace" :trace]]]
        (step log option
          (let [paths (layout e c (name field))
                link (str (get paths :dir) "/dangling")]
            (create-store e paths)
            (box e ["link" "missing" link])
            (refusal e c (assoc paths field link) "build"
                     (str "P/dangling is a link to missing, given as " option)
                     (str link ": No such file or directory"))))))))

(defn- nonempty-file? [[_ kind]]
  (and (starts-with? kind "file ") (pos? (parse-number (last (split kind " "))))))

(deftest beside [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "beside")
          paths (layout e c "paths")
          p (get paths :dir)]
      (create-store e paths)
      (step log "build"
        (let [output (str p "/index-out")
              run (invoke e c (assoc paths :output output) "build" "chain:other")
              library (str output "/chain/other/libchain_other.a")]
          (is (= 0 (get run :exit)) (str "beside the index: build status 0; stderr: " (get run :stderr)))
          (is (every? nonempty-file? (listing e [library (get paths :trace)]))
              "beside the index: P/index-out/chain/other/libchain_other.a and the trace are files that are not empty")))
      (step log "artifacts"
        (let [output (str p "/index-report")
              trace (str p "/traces/artifacts")
              run (invoke e c (assoc paths :output output :trace trace) "artifacts" "chain:gen")]
          (is (= 0 (get run :exit)) (str "beside the index: artifacts status 0; stderr: " (get run :stderr)))
          (is (every? nonempty-file? (listing e [output trace]))
              "beside the index: the report and the trace are not empty"))))))
