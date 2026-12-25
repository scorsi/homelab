(ns package.case.tool
  (:require [package.cases :refer [box create-store import keep-tree kept? object-path
                                   listing operation-timeout-ms relative root start-case store-tool tool]]
            [sexp-lang.string :refer [ends-with? join last-index-of split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(def fixtures "fixtures")
(def platform "x86_64-unknown-linux-gnu")
(def label "build-cli:hlab-build")

(defn- run [e arguments]
  (t/run e (assoc t/plain-fields :arguments arguments) operation-timeout-ms))

(defn- cas [e arguments]
  (get (store-tool e arguments) :stdout))

(defn- invoke [e verb arguments]
  (run e (into ["tool/tool" verb (str (root e) "/store-tool/cas-test-tool")] arguments)))

(defn- check-result [result status stdout stderr description]
  (is (= status (get result :exit)) (str description ": exit; stderr: " (get result :stderr)))
  (is (= stdout (get result :stdout)) (str description ": stdout; got " (get result :stdout)))
  (is (= stderr (get result :stderr)) (str description ": stderr; got " (get result :stderr))))

(defn- check-node [e store ref expected description]
  (check-result (tool e ["node" store ref]) 0 expected "" description))

(defn- refuse-node [e store ref reason description]
  (check-result (invoke e "node" [store ref]) 1 "" (str "tool: " reason ": " ref "\n") description))

(defn- place-fixture [e c name ref]
  (let [path (object-path c ref)]
    (box e ["mkdir" (subs path 0 (last-index-of path "/"))])
    (box e ["copy" (str fixtures "/" name ".obj") path])
    (box e ["mode" "444" path])))

(defn- candidate-line [revision]
  (str "candidate\t" platform "\t" revision "\n"))

(defn- named-line [name ref]
  (str "named\t" name "\t" ref "\n"))

(defn- package-line [name]
  (str "package\t" name "\tbuilt\t" platform "\n"))

(defn- tree-line [ref]
  (str "tree\t" ref "\n"))

(def left-ref "node,64,b3:202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f")
(def right-ref "node,65,b3:404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f")
(def tree-ref "tree,10,b3:000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")

(deftest node [case]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "nodes")
          store (get c :store)
          _ (create-store e c)
          nodes (into {} (mapv (fn [line] (split line " "))
                               (split-lines (t/read-file e (str fixtures "/references.txt")
                                                         operation-timeout-ms))))
          blobs (into {}
                      (for [name ["node-magic" "node-short" "node-trailing" "reference-algorithm"]]
                        [name (first (split-lines
                                      (cas e ["put-blob" store (str fixtures "/" name ".bin")])))]))
          refs (into nodes blobs)]
      (for [[name ref] nodes] (place-fixture e c name ref))
      (check-node e store (get refs "candidate")
                  (str (candidate-line "r1") (named-line "kit:left" left-ref)
                       (named-line "kit:right" right-ref))
                  "candidate fixture, including order of named packages")
      (check-node e store (get refs "rich-package")
                  (str (package-line "kit:rich")
                       "command\tbin/hlab-a\ncommand\tbin/hlab-b\n"
                       "artifact\tbin/asset\nbeside\truntime\n"
                       "artifact\tbin/hlab-b\nbeside\truntime\ncapability\tkernel\t/kernel\n"
                       (tree-line tree-ref)
                       "requires\tkit:left\t" left-ref "\nrequires\tkit:right\t" right-ref "\n")
                  "package fixture, including order of commands, artifacts, requirements and refs")
      (let [problems
            (keep (fn [[name reason]]
                    (let [ref (get refs name)
                          result (invoke e "node" [store ref])
                          expected [1 "" (str "tool: " reason ": " ref "\n")]
                          actual [(get result :exit) (get result :stdout) (get result :stderr)]]
                      (when (not (= expected actual))
                        [name {:expected expected :actual actual}])))
                  [["node-magic" "not a canonical store node"]
                   ["node-short" "not a canonical store node"]
                   ["payload-magic" "not a package manager payload"]
                   ["payload-short" "not a package manager payload"]
                   ["kind" "unknown HPKG kind"]
                   ["kind-before-version" "unknown HPKG kind"]
                   ["version" "unknown HPKG version"]
                   ["origin" "not a built package"]
                   ["truncated" "truncated node"]
                   ["count" "invalid list count"]
                   ["payload-trailing" "trailing bytes"]
                   ["node-trailing" "trailing bytes"]
                   ["requirement-tag" "unknown requirement tag"]
                   ["empty-requirements" "an artifact without requirement"]
                   ["reference-kind" "invalid reference"]
                   ["reference-algorithm" "invalid reference"]
                   ["reference-count" "reference count mismatch"]])]
        (is (= [] (into [] problems)) "all node fixtures have the documented status and streams"))
      (let [failure (str (root e) "/box/cas-failure")]
        (box e ["copy" "box/box" failure])
        (box e ["write" (str failure ".plan") "say store probe failed\nexit 19\n"])
        (check-result (run e ["tool/tool" "node" failure store (get refs "candidate")])
                      1 "" (str "store probe failed\ntool: " failure " read exited with status 19\n")
                      "a failing store tool's stderr and exit status")))))

(defn- last-field [line]
  (last (split line "\t")))

(defn- read-object [e store ref]
  (box e ["run" "read-object" (str operation-timeout-ms) "--"
          "store-tool/cas-test-tool" "read" store ref])
  (is (= "exited 0\n" (t/read-file e "read-object.status" operation-timeout-ms))
      (str "store reads " ref ": " (t/read-file e "read-object.err" operation-timeout-ms)))
  (let [hex (t/read-bytes e "read-object.out" operation-timeout-ms)]
    (box e ["remove" "read-object.pid" "read-object.status" "read-object.err" "read-object.out"])
    hex))

(defn- put-candidate [e store name refs]
  (let [result (tool e (into ["candidate" store name] refs))
        output (get result :stdout)
        [candidate package :as lines] (split-lines output)]
    (is (= 2 (count lines)) (str name ": prints exactly two references"))
    (is (= (str candidate "\n" package "\n") output) (str name ": one LF per reference"))
    (is (= "" (get result :stderr)) (str name ": no stderr"))
    (cas e ["verify" store "check"])
    [candidate package]))

(defn- digits-hex [number]
  (let [padded (str "0000" number)
        digits (subs padded (- (count padded) 4))]
    (apply str (for [i (range 4)] (str "3" (subs digits i (+ i 1)))))))

(defn- check-bound-tree [e store tree blob]
  (let [refs (split-lines (cas e ["closure" store tree]))
        child (first (filter (fn [ref] (and (starts-with? ref "tree,") (not (= tree ref)))) refs))
        outer (read-object e store tree)
        inner (read-object e store child)
        [_ _ child-id] (split child ",")
        [_ _ blob-id] (split blob ",")
        child-ref (str "02d9c300000000000001" (subs child-id 3))
        blob-ref (str "01010000000000000001" (subs blob-id 3))]
    ; HCAS tree v1, count 1025; 1,024 directory entries and one symlink.
    (is (= 50202 (/ (count outer) 2)) "root tree canonical size: 10 + 1024 * 49 + 16")
    (is (= 50137 (/ (count inner) 2)) "child tree canonical size: 10 + 1023 * 49")
    (is (= #{tree child blob} (into #{} refs)) "the tree shares exactly one subtree and one blob")
    (is (= "48434153020101040000" (subs outer 0 20)) "root has 1,025 entries")
    (is (= "484341530201ff030000" (subs inner 0 20)) "child has 1,023 entries")
    (is (= "067a2d6c696e6b030600746172676574" (subs outer (- (count outer) 32)))
        "root ends with z-link to target")
    (is (every? (fn [i]
                  (let [offset (+ 20 (* 98 (- i 1)))]
                    (= (str "0564" (digits-hex i) "02" child-ref)
                       (subs outer offset (+ offset 98)))))
                (range 1 1025))
        "all directories d0001 through d1024 reference the same child tree")
    (is (every? (fn [i]
                  (let [offset (+ 20 (* 98 (- i 1)))
                        entry (subs inner offset (+ offset 98))
                        name (str "0566" (digits-hex i))]
                    (or (= (str name "00" blob-ref) entry)
                        (= (str name "01" blob-ref) entry))))
                (range 1 1024))
        "all files f0001 through f1023 reference the input blob")
    ; The root itself is not counted; each occurrence of its child tree is counted.
    (is (= 1048577 (+ 1 (* 1024 (+ 1 (/ (- (/ (count inner) 2) 10) 49)))))
        "the shared tree expands to 1,048,577 entries")))

(deftest candidate [case]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "candidates")
          store (get c :store)
          _ (create-store e c)
          r (root e)]
      (box e ["mkdir" "first/bin" "second"])
      (box e ["write" "first/bin/hlab-one" "a"])
      (box e ["mode" "755" "first/bin/hlab-one"])
      (box e ["write" "second/other" "b"])
      (let [tree (import e c (str r "/first"))
            other (import e c (str r "/second"))
            blob (first (split-lines (cas e ["put-blob" store (str r "/first/bin/hlab-one")])))
            [valid-candidate valid-package :as valid] (put-candidate e store "valid" [tree])]
        (keep-tree e store)
        (is (= valid (put-candidate e store "valid" [tree])) "publishing existing objects succeeds")
        (is (kept? e store) "publishing existing objects leaves the store identical")
        (check-node e store valid-candidate (str (candidate-line "r1") (named-line label valid-package))
                    "valid candidate")
        (check-node e store valid-package (str (package-line label) (tree-line tree)) "valid package")
        (for [[name command-and-artifact]
              [["version" nil]
               ["prefix" "command\tbuild\n"]
               ["beside" "command\tbin/hlab-build\nartifact\tbin/hlab-build\nbeside\truntime\n"]
               ["collision" ""]
               ["shared-directory" "command\tbin/hlab-one\n"]
               ["tree-entry-bound" ""]]]
          (let [inputs (sexp-lang.core/case name
                         "shared-directory" [tree other] "tree-entry-bound" [blob] [tree])
                labels (sexp-lang.core/case name
                         "shared-directory" ["kit:one" "kit:two"]
                         "collision" [label "build-cli:other"] [label])
                [candidate package] (put-candidate e store name inputs)
                candidate-output (get (tool e ["node" store candidate]) :stdout)
                second-package (when (= 2 (count labels))
                                 (last-field (last (split-lines candidate-output))))]
            (check-node e store candidate
                        (str (candidate-line "r1") (named-line (first labels) package)
                             (when second-package (named-line (second labels) second-package)))
                        (str name " candidate"))
            (when second-package
              (is (not (= package second-package)) (str name ": two distinct packages"))
              (check-node e store second-package
                          (str (package-line (second labels))
                               (tree-line (if (= name "shared-directory") other tree)))
                          (str name " second package")))
            (sexp-lang.core/case name
              "version"
              (let [bytes (read-object e store valid-package)
                    ; 56-byte node envelope, then HPKG and its one-byte kind.
                    version-offset (* 2 61)]
                (refuse-node e store package "unknown HPKG version" "version package")
                (is (= (str (subs bytes 0 version-offset) "02" (subs bytes (+ version-offset 2)))
                       (read-object e store package))
                    "version package differs from the valid package only in version byte 2"))
              "tree-entry-bound"
              (let [output (get (tool e ["node" store package]) :stdout)
                    bound-tree (last-field (last (split-lines output)))]
                (check-node e store package (str (package-line label) (tree-line bound-tree))
                            "tree-entry-bound package")
                (check-bound-tree e store bound-tree blob))
              (check-node e store package
                          (str (package-line (first labels)) command-and-artifact (tree-line tree))
                          (str name " first package")))))
        (let [path (object-path c valid-package)]
          (box e ["mode" "600" path])
          (box e ["write" path "other bytes"])
          (keep-tree e store)
          (check-result (invoke e "candidate" [store "valid" tree])
                        1 "" (str "tool: " path " exists with other bytes\n")
                        "publishing where different bytes already exist")
          (is (kept? e store) "a conflicting publication leaves the store identical"))))
    ; The separate vectors scenario owns byte-for-byte comparison with the committed vectors.
    (box e ["mkdir" "vectors"])
    (tool e ["vectors" (str (root e) "/vectors")])
    (for [[file expected] [["accepted.tsv" 15] ["refused.tsv" 53]]]
      (let [text (t/read-file e (str "vectors/" file) operation-timeout-ms)]
        (is (ends-with? text "\n") (str file " ends in LF"))
        (is (= expected (dec (count (split text "\n" -1)))) (str file ": expected number of lines"))))))

(def usage
  (str "tool node CAS-TEST-TOOL STORE REF\n"
       "tool candidate CAS-TEST-TOOL STORE CASE REF [REF]\n"
       "tool vectors CAS-TEST-TOOL DIRECTORY\n"))

(deftest wrong-command-lines [case]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [r (root e)
          c (start-case e "judge")
          store (get c :store)
          vectors (str (get c :dir) "/vectors")
          cas-path (str r "/store-tool/cas-test-tool")
          input (str r "/input")
          _ (box e ["mkdir" input vectors])
          _ (box e ["write" (str input "/data") "a"])
          _ (create-store e c)
          tree (import e c input)
          blob (first (split-lines (cas e ["put-blob" store (str input "/data")])))
          [_ package] (put-candidate e store "valid" [tree])
          malformed "tree,one,b3:not-a-digest"]
      (for [[description arguments]
            [["no verb" []]
             ["unknown verb" ["unknown" cas-path vectors]]
             ["node missing ref" ["node" cas-path store]]
             ["node extra ref" ["node" cas-path store package package]]
             ["node malformed ref" ["node" cas-path store malformed]]
             ["candidate missing ref" ["candidate" cas-path store "valid"]]
             ["candidate extra ref" ["candidate" cas-path store "valid" tree tree]]
             ["candidate malformed ref" ["candidate" cas-path store "valid" malformed]]
             ["unknown candidate case" ["candidate" cas-path store "unknown" tree]]
             ["shared-directory missing second tree" ["candidate" cas-path store "shared-directory" tree]]
             ["shared-directory extra ref" ["candidate" cas-path store "shared-directory" tree tree tree]]
             ["valid given a blob" ["candidate" cas-path store "valid" blob]]
             ["tree-entry-bound given a tree" ["candidate" cas-path store "tree-entry-bound" tree]]
             ["shared-directory given a blob as second tree"
              ["candidate" cas-path store "shared-directory" tree blob]]
             ["shared-directory given a malformed second ref"
              ["candidate" cas-path store "shared-directory" tree malformed]]
             ["vectors missing directory" ["vectors" cas-path]]
             ["vectors extra directory" ["vectors" cas-path vectors vectors]]]]
        (do
          (keep-tree e (get c :dir))
          (check-result (run e (into ["tool/tool"] arguments)) 2 "" usage description)
          (is (kept? e (get c :dir))
              (str description ": the store and vectors directory are unchanged")))))))

(defn- engine-plan [e stand-in lines]
  (box e ["write" (str stand-in ".plan") (str (join "\n" lines) "\n")]))

(defn- engine-arguments [dir report labels]
  (into ["artifacts" "--config" (str dir "/config")
         "--workspace" (str dir "/workspace") "--store" (str dir "/store")
         "--index" (str dir "/index") "--scratch" (str dir "/scratch")
         "--trace" (str dir "/trace") "--consumer" "build-cli" "--emit" report]
        labels))

(defn- check-record [record arguments variables input mode]
  (let [lines (split-lines record)
        ; The contract does not settle whether the verb is among the recorded arguments.
        arguments (if (= "argument artifacts" (first lines)) arguments (rest arguments))
        argument-lines (mapv (fn [value] (str "argument " value)) arguments)
        remaining (vec (drop (count argument-lines) lines))
        environment (vec (take (- (count remaining) 2) remaining))]
    (is (= record (str (join "\n" lines) "\n")) "record lines are LF-terminated")
    (is (= argument-lines (vec (take (count argument-lines) lines))) "arguments in call order")
    (is (every? (fn [line] (starts-with? line "environment ")) environment)
        "only environment lines occur between arguments and input")
    (is (= environment (vec (sort environment))) "environment variables in bytewise order")
    (for [[name value] variables]
      (is (some (fn [line] (= line (str "environment " name "=" value))) environment)
          (str name " is recorded with its supplied value")))
    (is (= [(str "input " input) (str "report-directory " mode)]
           (vec (drop (count environment) remaining)))
        "the record ends with the input count and report-directory mode")))

(defn- check-report [e c report expected]
  (is (= expected (t/read-bytes e (relative c report) operation-timeout-ms))
      "the report matches the hand-written canonical bytes"))

(deftest engine [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [dir (str (root e) "/engine")
          stand-in (str dir "/hlab-build")
          expected (into {}
                         (for [line (split-lines
                                     (t/read-file e
                                                  "repo/system/package-systemtest/fixtures/tool/engine-reports.hex"
                                                  operation-timeout-ms))]
                           (let [[name & fields] (split line " ")]
                             [name (apply str fields)])))]
      (box e ["copy" "tool" dir])
      (box e ["rename" (str dir "/tool") stand-in])
      (for [name ["empty-outputs" "consumer" "different-labels" "more-labels" "no-target"]]
        (t/step log (str "report " name)
          (let [c (start-case e name)
                base (get c :dir)
                report (str base "/report")
                ; Here given-last and sorted-last agree for different-labels.
                labels (if (= name "different-labels")
                         ["build-cli:alpha" "build-cli:zulu"]
                         ["build-cli:zulu" "build-cli:alpha"])
                arguments (engine-arguments base report labels)]
            (engine-plan e stand-in [(str "report " name) "exit 0"])
            (check-result (run e (into [stand-in] arguments)) 0 "" "" name)
            (check-report e c report (get expected name)))))
      (t/step log "record, replace-private, streams and exit"
        (let [c (start-case e "replacement")
              base (get c :dir)
              private (str base "/private")
              aside (str base "/aside")
              before (str base "/before")
              after (str base "/after")
              report (str private "/report")
              arguments (engine-arguments base report ["build-cli:zulu" "build-cli:alpha"])
              variables {"Z_ENGINE_PROBE" "last=with spaces" "A_ENGINE_PROBE" "first"}]
          (box e ["mkdir" private])
          (box e ["mode" "750" private])
          (box e ["write" (str private "/original") "kept"])
          (engine-plan e stand-in [(str "record " before)
                                   (str "replace-private " aside)
                                   (str "record " after)
                                   "report empty-outputs"
                                   "say-output first output" "say-error first error"
                                   "say-output second output" "say-error second error"
                                   "exit 19"])
          (check-result (t/run e {:arguments (into [stand-in] arguments)
                                  :directory "." :environment variables :input nil}
                               operation-timeout-ms)
                        19 "first output\nsecond output\n" "first error\nsecond error\n"
                        "ordered stream lines followed by exit 19")
          (check-record (t/read-file e (relative c before) operation-timeout-ms)
                        arguments variables 0 "750")
          (check-record (t/read-file e (relative c after) operation-timeout-ms)
                        arguments variables 0 "700")
          (let [entries (listing e [aside private])]
            (is (= [aside (str aside "/original") (str aside "/owned")
                    private report (str private "/sentinel")]
                   (mapv first entries))
                "the old directory moves aside with owned; the report goes in the replacement")
            (is (starts-with? (second (nth entries 2)) "file ") "owned is a regular file"))
          (is (= "kept" (t/read-file e (relative c (str aside "/original")) operation-timeout-ms))
              "the renamed directory keeps its original file")
          (is (= ["foreign"]
                 (split-lines (t/read-file e (relative c (str private "/sentinel")) operation-timeout-ms)))
              "the replacement directory holds the foreign sentinel")
          (check-report e c report (get expected "empty-outputs"))))
      (t/step log "record with no report directory"
        (let [c (start-case e "missing-report-directory")
              base (get c :dir)
              record (str base "/seen")
              arguments (engine-arguments base (str base "/absent/report") ["build-cli:alpha"])]
          (engine-plan e stand-in [(str "record " record) "exit 0"])
          (check-result (t/run e (assoc t/plain-fields :arguments (into [stand-in] arguments) :input "x")
                               operation-timeout-ms)
                        0 "" "" "record without a report directory")
          (check-record (t/read-file e (relative c record) operation-timeout-ms)
                        arguments {} 1 "absent")))
      (t/step log "signal SIGTERM"
        (let [base (get (start-case e "signalled") :dir)
              arguments (engine-arguments base (str base "/report") ["build-cli:alpha"])]
          (engine-plan e stand-in ["signal SIGTERM" "exit 0"])
          (let [result (run e (into [stand-in] arguments))]
            (is (= nil (get result :exit)) "the engine did not exit normally")
            (is (= 15 (get result :signal)) "the engine ended by SIGTERM"))))
      (let [base (get (start-case e "wrong") :dir)
            arguments (engine-arguments base (str base "/report") ["build-cli:alpha"])]
        (for [[name plan command]
              [["relative path in a plan" ["record relative" "exit 0"] arguments]
               ["plan without a final exit" ["say-output text"] arguments]
               ["wrong verb" ["exit 0"] ["build"]]
               ["unpaired option" ["exit 0"] ["artifacts" "--config"]]]]
          (t/step log name
            (engine-plan e stand-in plan)
            (let [result (run e (into [stand-in] command))
                  diagnostic (get result :stderr)]
              (is (= 125 (get result :exit)) (str "the stand-in refuses: " diagnostic))
              (is (and (starts-with? diagnostic "hlab-build: ")
                       (> (count diagnostic) (count "hlab-build: \n")))
                  (str "the stand-in names itself and gives a reason: " diagnostic)))))))))
