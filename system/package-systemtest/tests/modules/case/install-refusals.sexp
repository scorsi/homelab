(ns package.case.install-refusals
  "install-refusals of docs/cases.md: installations of objects that the tool wrote, which the
  package manager refuses, and what a refused installation writes."
  (:require [package.cases :refer [box create-store import install-refused object-path
                                   opening-calls operation-timeout-ms packager root start-case
                                   store-tool tool traced writing-calls]]
            [sexp-lang.string :refer [ends-with? includes? join split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def label "build-cli:hlab-build")

; 1. The judge of writes.

; The calls of the judge, as docs/cases.md lists them: a call taken out of the support's lists is
; missed also when the command of this test does not make it.
(def documented-writing-calls
  ["creat" "mkdir" "mkdirat" "mknod" "mknodat" "link" "linkat" "symlink" "symlinkat" "rename"
   "renameat" "renameat2" "unlink" "unlinkat" "rmdir" "truncate" "chmod" "fchmod" "fchmodat"
   "fchmodat2"])

(def documented-opening-calls ["open" "openat" "openat2"])

(defn- among
  "The lines of the calls of those names that hold the text."
  [calls names text]
  (filterv (fn [[name line]]
             (and (some (fn [n] (= n name)) names) (includes? line text)))
           calls))

(defn- creating-openings
  "The openings of the path that have O_CREAT: the second last field of their line."
  [calls path]
  (filterv (fn [[_ line]]
             (let [fields (split line " ")]
               (odd? (quot (parse-number (nth fields (- (count fields) 2))) 64))))
           (among calls documented-opening-calls (str "\"" path "\" "))))

(deftest judge [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "judge")
          dir (get c :dir)
          control (str dir "/control")
          made (str control ".d")
          renamed (str made "/control")
          program (str (root e) "/box/box")]
      (step log "the judge sees each kind of write"
        (let [written (traced e c "writes"
                              [program "write" control "x" ";" "mkdir" made ";"
                               "rename" control renamed ";" "mode" "700" renamed ";" "remove" made]
                              operation-timeout-ms)
              calls (get written :calls)]
          (t/succeeded (get written :run))
          (is (= 1 (count (creating-openings calls control)))
              "the judge sees each kind of write: an opening that creates control")
          (is (= 1 (count (among calls ["mkdir" "mkdirat"] (str "\"" made "\" "))))
              "the judge sees each kind of write: the mkdir")
          (is (= 1 (count (among calls ["rename" "renameat" "renameat2"]
                                 (str "\"" renamed "\""))))
              "the judge sees each kind of write: a rename to control.d/control")
          (is (= 1 (count (among calls ["chmod" "fchmod" "fchmodat" "fchmodat2"] renamed)))
              "the judge sees each kind of write: a change of mode")
          ; The box removes by a descriptor of the directory and a name in it.
          (is (= 1 (count (among calls ["unlink" "unlinkat"] (str "<\"" made "\"> \"control\""))))
              "the judge sees each kind of write: the removals, of the file")
          (is (= 1 (count (among calls ["rmdir" "unlinkat"] (str "<\"" dir "\"> \"control.d\""))))
              "the judge sees each kind of write: the removals, of the directory")))
      (step log "it counts nothing for a command that only looks"
        (let [looked (traced e c "looks" [program "list" dir] operation-timeout-ms)
              trace (t/read-file e "judge/looks.trace" operation-timeout-ms)]
          (t/succeeded (get looked :run))
          ; The exemption is shown only when the launcher did open its terminal.
          (is (includes? trace "\"/dev/tty\" 2050 ")
              "it counts nothing for a command that only looks: the launcher opens its terminal")
          (is (= [] (get looked :calls))
              (str "it counts nothing for a command that only looks, "
                   "the terminal of the launcher included"))))
      (step log "the calls of the judge"
        (is (= documented-writing-calls writing-calls)
            "the judge counts the twenty calls that write")
        (is (= documented-opening-calls opening-calls)
            "the judge looks at the flags of the three openings")))))

; 2. Packages that the package manager refuses by their nodes.

(defn- make-tree
  "Makes the directory DIR/name with one file, executable, at the path file below it."
  [e c name directory file]
  (let [tree (str (get c :dir) "/" name)
        path (str tree "/" file)]
    (box e ["mkdir" (str tree directory) ";" "write" path "#!/bin/true\n" ";" "mode" "755" path])
    tree))

(defn- candidate
  "The tool's candidate of that case in the store of the case, from the reference: [candidate
  first-package-node]. The store verifies."
  [e c problem ref]
  (let [refs (split-lines (get (tool e ["candidate" (get c :store) problem ref]) :stdout))]
    (is (= 2 (count refs)) (str problem ": tool candidate prints two references"))
    (store-tool e ["verify" (get c :store) "check"])
    refs))

; [problem, directory of the tree, path of its file, standard error after "error node NODE",
; or after "error node" for the collision, which names no node]
(def invalid-problems
  [["version" "" "hlab-build" true ": unknown package format version 2"]
   ["prefix" "" "hlab-build" true ": command build of a built package does not start with hlab-"]
   ["beside" "/bin" "bin/hlab-build" true
    ": bin/hlab-build requires beside \"runtime\", and bin/runtime is not a file of the package"]
   ["collision" "" "hlab-build" false
    " packages build-cli:hlab-build and build-cli:other both provide hlab-build"]])

(deftest invalid-node [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[problem directory file names-node? message] invalid-problems]
      (step log problem
        (let [c (start-case e problem)
              _ (create-store e c)
              tree (import e c (make-tree e c "F" directory file))
              [ref node] (candidate e c problem tree)
              refused (install-refused e c problem ref true)
              expected (str "error node" (if names-node? (str " " node) "") message "\n")]
          (is (= expected (get refused :stderr))
              (str problem ": standard error is one line, " expected)))))))

; 3. A tree with more entries than the bound.

; The support's traced cannot serve here: the count opens a tree of 1,025 directories, and the
; trace of the openings has more than the 1,048,576 bytes that an environment gives back. This
; judges the twenty calls that write, which leaves a short trace, and not the openings: a
; staging directory made before the refusal is seen, an opening that writes alone is not.
(defn- writing-calls-of
  "The run of hlab-package install of the candidate under the tracer, with its enter lines of the
  calls that write."
  [e c candidate]
  (let [trace (str (get c :dir) "/writes.trace")
        run (t/run e
                   (assoc t/plain-fields
                          :arguments
                          [(str (root e) "/tracer/tracer") "--output" trace
                           "--calls" (join "," writing-calls) "--"
                           (str (root e) "/packager/hlab-package") "install"
                           "--store" (get c :store) "--candidate" candidate
                           "--root" (str (get c :destination) "/root")])
                   operation-timeout-ms)
        lines (split-lines (t/read-file e "entry-bound/writes.trace" operation-timeout-ms))]
    (is (= "tracer 1" (first lines)) "entry-bound: the trace is one of the tracer")
    (is (some (fn [line] (starts-with? line "end 0 ")) lines)
        "entry-bound: the trace sees the command end")
    {:run run :calls (filterv (fn [line] (starts-with? line "enter ")) lines)}))

(deftest entry-bound [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (start-case e "entry-bound")
          source (str (get c :dir) "/source")
          _ (create-store e c)
          _ (box e ["write" source "shared file\n"])
          blob (first (split-lines
                        (get (store-tool e ["put-blob" (get c :store) source]) :stdout)))
          [ref node] (candidate e c "tree-entry-bound" blob)
          refused (install-refused e c "entry-bound" ref false)
          traced (writing-calls-of e c ref)]
      (is (= (str "error node " node ": the tree holds more than 1048576 entries\n")
             (get refused :stderr))
          "entry-bound: standard error is error node NODE: the tree holds more than 1048576 entries")
      (is (= 1 (get (get traced :run) :exit)) "entry-bound: the traced installation is refused")
      (is (= [] (get traced :calls))
          "entry-bound: the count is judged before anything is written"))))

; 4. Objects that are missing or corrupt.

(defn- damage
  "Removes the object, or changes its sixth byte."
  [e path removed?]
  (if removed?
    (box e ["remove" path])
    (box e ["mode" "644" path ";" "patch" path "5" "58"])))

; [problem, object, removed or else changed, CODE, what standard error ends with around the
; object's reference, traced]. The blob is not traced: the tree is read while the files are
; written, and what was written is removed.
(def broken-objects
  [["blob" :blob true "store" "missing " (str " at \"hlab-build\" of package " label) false]
   ["tree" :tree true "store" "missing " (str " at \".\" of package " label) true]
   ["node" :package true "store" "missing " (str " as package " label " of the candidate") true]
   ["corrupt" :package false "store-corrupt" "corrupt "
    (str " as package " label " of the candidate") true]
   ["corrupt-tree" :tree false "store-corrupt" "corrupt "
    (str " at \".\" of package " label) true]])

(deftest missing-or-corrupt [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[problem object removed? code what where traced?] broken-objects]
      (step log problem
        (let [c (start-case e problem)
              _ (create-store e c)
              source (make-tree e c "F" "" "hlab-build")
              tree (import e c source)
              [ref package] (candidate e c "valid" tree)
              blob (first (split-lines
                            (get (store-tool e ["put-blob" (get c :store) (str source "/hlab-build")])
                                 :stdout)))
              installed (str (get c :dir) "/installed")
              _ (t/succeeded
                  (packager e ["install" "--store" (get c :store) "--candidate" ref
                               "--root" installed]
                            operation-timeout-ms))
              _ (is (= "same\n" (get (box e ["same-tree" source installed]) :stdout))
                    (str problem ": the candidate installs, and its root is the same tree as F"))
              broken (get {:blob blob :tree tree :package package} object)
              _ (damage e (object-path c broken) removed?)
              refused (install-refused e c problem ref traced?)
              stderr (get refused :stderr)
              start (str "error " code " ")
              end (str what broken where "\n")]
          (is (and (= 1 (count (split-lines stderr)))
                   (starts-with? stderr start)
                   (ends-with? stderr end))
              (str problem ": standard error is one line, " start "then anything, then " end
                   "it is " stderr)))))))
