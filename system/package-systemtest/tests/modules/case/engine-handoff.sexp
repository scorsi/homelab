(ns package.case.engine-handoff
  "What hlab-package candidate gives the engine and takes back (docs/cases.md)."
  (:require [package.cases :refer [box candidate-arguments create-store keep-tree kept? listing
                                    operation-timeout-ms packager relative root stand-in-engine
                                    start-case write-configs]]
            [sexp-lang.string :refer [ends-with? includes? split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def label "build-cli:hlab-build")
(def probe-variable "M0006_PROBE")
(def engine-error "error build hlab-build artifacts for project build-cli exited with status 9\n")
(def probe-error (str "engine probe stderr\n" engine-error))
(def probe-build "[(flat \"second\") (flat \"hlab-build\")]")

(defn- prepare [e c build]
  (create-store e c)
  (write-configs e c)
  ; A report without artifacts can satisfy this package: the package declares no commands.
  (box e ["write" "repo/system/build-cli/package.sexp"
          (str "(ns package (:require [package.core :refer [defpackage flat]]))\n"
               "(defpackage ^{:export :public} hlab-build\n"
               "  {:build " build " :commands [] :requires []})\n")])
  nil)

(defn- read-text [e c path]
  (t/read-file e (relative c path) operation-timeout-ms))

(defn- read-record [e c path row]
  (split-lines
    (try (read-text e c path)
         (catch :test/no-file _
           (is false (str row ": no engine record at " path))))))

(defn- probe-engine [e c seen]
  (stand-in-engine e c [(str "record " seen)
                        "say-output engine probe stdout"
                        "say-error engine probe stderr"
                        "exit 9"]))

(defn- environment-lines [lines]
  (mapv (fn [line] (if (starts-with? line "environment PWD=") "environment PWD" line))
        (filterv (fn [line] (starts-with? line "environment ")) lines)))

(defn- private-directory? [work directory]
  (let [prefix (str work "/hlab-package.")]
    (and (starts-with? directory prefix)
         (= (+ (count prefix) 6) (count directory))
         (not (includes? (subs directory (count prefix)) "/")))))

(defn- empty-directory? [e path]
  (= [[path "directory"]] (listing e [path])))

(deftest protocol [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "protocol")
          dir (get c :dir)
          work (get c :private)
          store (get c :store)
          seen (str dir "/seen")
          baseline (str dir "/baseline")
          environment-row "it is given an empty environment, and no input"
          _ (prepare e c probe-build)
          expected-environment
          (step log "control"
            (let [engine (stand-in-engine e c [(str "record " baseline) "exit 0"])
                  control (t/run e (assoc t/plain-fields :arguments
                                          [engine "artifacts" "--emit" (str work "/baseline.report")])
                                 operation-timeout-ms)]
              (is (= 0 (get control :exit))
                  (str environment-row ": the control engine exits with 0: " (get control :stderr)))
              (environment-lines (read-record e c baseline environment-row))))
          engine (probe-engine e c seen)
          arguments (candidate-arguments c engine "protocol" work [label label])
          _ (keep-tree e store)
          run (t/run e {:arguments (into [(str (root e) "/packager/hlab-package")] arguments)
                        :directory "." :environment {probe-variable "caller"}
                        :input "caller input\n"}
                     operation-timeout-ms)
          _ (step log "the streams of the engine are those of the command"
              (is (= 1 (get run :exit)) (str "the command exits with status 1: " (get run :stderr)))
              (is (= "engine probe stdout\n" (get run :stdout)) "standard output is the engine's line")
              (is (= probe-error (get run :stderr)) "standard error is the engine's line and the refusal"))
          lines (read-record e c seen "what the engine is given")
          given (filterv (fn [line] (starts-with? line "argument ")) lines)]
      (step log "what the engine is given"
        (let [expected ["artifacts"
                        "--config" (str dir "/build-config")
                        "--workspace" (str (root e) "/repo")
                        "--store" store "--index" (str dir "/index")
                        "--scratch" (str dir "/scratch") "--trace" (str dir "/trace")
                        "--consumer" "build-cli" "--emit"]
              report-position (count expected)
              ending "/build-cli.report"]
          (is (= (+ report-position 3) (count given))
              (str "the exact number of engine arguments: " given))
          (let [report (nth given report-position)]
            (is (and (starts-with? report "argument ") (ends-with? report ending)
                     (private-directory? work (subs report (count "argument ")
                                                   (- (count report) (count ending)))))
                (str "the engine report is PRIVATE/hlab-package.XXXXXX/build-cli.report: " report))
            (is (= (into (mapv (fn [argument] (str "argument " argument)) expected)
                         [report "argument build-cli:hlab-build" "argument build-cli:second"])
                   given)
                (str "the exact engine arguments, with sorted labels each once: " given)))))
      (step log environment-row
        (is (= expected-environment (environment-lines lines))
            (str environment-row ": the variables and their values match the control, PWD by name"))
        (is (= ["input 0"] (filterv (fn [line] (starts-with? line "input ")) lines))
            (str environment-row ": the engine reads zero bytes")))
      (step log "the directory of the report is the command's own"
        (is (= ["report-directory 700"]
               (filterv (fn [line] (starts-with? line "report-directory ")) lines))
            "the engine sees mode 0700 on the private directory"))
      (step log "nothing is left"
        (is (empty-directory? e work) "PRIVATE is empty")
        (is (kept? e store) "the store is the same tree")))))

(deftest private-mode [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "the mode of the private directory does not come from the mask of the caller"]
      (step log row
        (let [c (start-case e "private-mode")
              dir (get c :dir)
              seen (str dir "/seen")
              capture (str dir "/candidate")
              _ (prepare e c probe-build)
              engine (probe-engine e c seen)
              arguments (candidate-arguments c engine "private-mode" (get c :private) [label label])]
          ; Give the box a full operation timeout to collect the child, and time to report its result.
          (t/succeeded
            (t/run e
                   (assoc t/plain-fields :arguments
                          (into ["box/box" "mask" "777" ";"
                                 "run" capture (str operation-timeout-ms) "--"
                                 (str (root e) "/packager/hlab-package")]
                                arguments))
                   (* 2 operation-timeout-ms)))
          (is (= "exited 1\n" (read-text e c (str capture ".status")))
              "the command under mask 777 exits with status 1")
          (is (= probe-error (read-text e c (str capture ".err")))
              "standard error under mask 777 is the engine's line and the refusal")
          (is (= ["report-directory 700"]
                 (filterv (fn [line] (starts-with? line "report-directory "))
                          (read-record e c seen row)))
              (str row ": the engine sees mode 0700 under mask 777")))))))

(defn- check-replacement [e c work aside]
  (let [entries (listing e [work])
        directory (first (second entries))
        report (str directory "/build-cli.report")
        sentinel (str directory "/sentinel")]
    (is (empty-directory? e aside) "the directory moved aside is empty")
    (is (and (string? directory) (private-directory? work directory))
        (str "the replacement is named PRIVATE/hlab-package.XXXXXX: " entries))
    (is (= [work directory report sentinel] (mapv first entries))
        (str "the work directory holds just the replacement with its report and sentinel: " entries))
    (is (= ["directory" "directory"] (mapv second (take 2 entries)))
        "the replacement at the name the command created is a directory")
    (is (every? (fn [[_ kind]] (starts-with? kind "file ")) (drop 2 entries))
        "the replacement's report and sentinel are regular files")
    (is (= "foreign" (read-text e c sentinel)) "the replacement's sentinel still holds foreign")
    directory))

(deftest replaced-directory [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[revision status] [["replaced-succeeds" 0] ["replaced-fails" 9]]]
      (let [c (start-case e revision)
            dir (get c :dir)
            store (get c :store)
            work (get c :private)
            aside (str dir "/aside")]
        (prepare e c probe-build)
        (step log revision
          (let [_ (keep-tree e store)
                engine (stand-in-engine e c [(str "replace-private " aside)
                                              "report empty-outputs" (str "exit " status)])
                run (packager e (candidate-arguments c engine revision work [label])
                              operation-timeout-ms)
                _ (is (= 1 (get run :exit))
                      (str "the replaced directory makes the command exit with status 1: "
                           (get run :stderr)))
                directory (check-replacement e c work aside)
                removal (str "error system cannot remove " directory
                             ": it is no longer the directory that was created\n")]
            (is (= "" (get run :stdout)) "the command prints nothing on standard output")
            (if (= status 0)
              (do
                (is (= removal (get run :stderr)) "the command names the replacement")
                (is (not (kept? e store)) "the candidate is in the store when the engine succeeded"))
              (do
                (is (= (str engine-error removal) (get run :stderr))
                    "the command names the replacement after reporting the engine failure")
                (is (kept? e store) "the store is unchanged when the engine failed")))))
        (when (= status 0)
          (step log "preparing it again finds everything"
            (let [retry (str dir "/retry")
                  engine (stand-in-engine e c ["report empty-outputs" "exit 0"])
                  arguments (candidate-arguments c engine revision retry [label])]
              (box e ["mkdir" retry])
              (keep-tree e store)
              (t/succeeded (packager e arguments operation-timeout-ms))
              (is (kept? e store)
                  "preparing the successful candidate again leaves the same store tree"))))))))

(def wrong-reports
  [[["report consumer" "exit 0"]
    "error build artifact report for project build-cli: consumer is other\n"]
   [["report different-labels" "exit 0"]
    "error build artifact report for project build-cli: targets differ from those asked\n"]
   [["report more-labels" "exit 0"]
    "error build artifact report for project build-cli: targets differ from those asked\n"]
   [["report no-target" "exit 0"]
    "error build artifact report for project build-cli: no target\n"]
   [["signal SIGTERM" "exit 0"]
    "error build hlab-build artifacts for project build-cli was killed by signal 15\n"]])

(deftest wrong-report [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "wrong-report")
          store (get c :store)
          work (get c :private)]
      (prepare e c probe-build)
      (for [[plan diagnostic] wrong-reports]
        (step log (first plan)
          (let [engine (stand-in-engine e c plan)
                _ (keep-tree e store)
                run (packager e (candidate-arguments c engine "wrong-report" work [label])
                              operation-timeout-ms)]
            (is (= 1 (get run :exit)) "the command exits with status 1")
            (is (= diagnostic (get run :stderr)) (str "standard error is " diagnostic))
            (is (= "" (get run :stdout)) "standard output is empty")
            (is (kept? e store) "the refused report leaves the same store tree")
            (is (empty-directory? e work) "PRIVATE is empty")
            (let [trace (get c :trace)]
              (is (= [[trace "absent"]] (listing e [trace]))
                  "the trace of the case is not there"))))))))

(deftest absent-work [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "absent-work")
          dir (get c :dir)
          work (str dir "/absent-work")
          seen (str dir "/seen")
          trace (get c :trace)
          store (get c :store)
          paths [seen trace work]
          absent (mapv (fn [path] [path "absent"]) paths)
          _ (prepare e c "[]")
          engine (stand-in-engine e c [(str "record " seen) "exit 0"])
          _ (is (= absent (listing e paths))
                "nothing was started, and nothing written: the three paths start absent")
          _ (keep-tree e store)
          run (packager e (candidate-arguments c engine "absent-work" work [label])
                        operation-timeout-ms)
          stderr (get run :stderr)]
      (is (= 1 (get run :exit))
          "a private directory is required, also when no engine runs")
      (is (and (string? stderr) (= 1 (count (split-lines stderr)))
               (starts-with? stderr "error system ")
               (ends-with? stderr ": No such file or directory\n"))
          "the failure is the system's, with its reason")
      (step log "nothing was started, and nothing written"
        (is (= "" (get run :stdout)) "nothing was started, and nothing written: stdout is empty")
        (is (= absent (listing e paths))
            "nothing was started, and nothing written: the record, trace and work directory are absent")
        (is (kept? e store) "nothing was started, and nothing written: the store is the same tree")))))
