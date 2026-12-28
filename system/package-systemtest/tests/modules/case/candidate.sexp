(ns package.case.candidate
  (:require [package.cases :as p]
            [sexp-lang.string :refer [ends-with? split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def operation-ms p/operation-timeout-ms)
(def build-ms 90000)
(def a "sample:hlab-sample")
(def b "sample-tool:hlab-sample-tool")
(def platform "x86_64-unknown-linux-gnu")
(def fixture-labels #{a b "long-platform:sample"})
(def runtime ["ld-linux-x86-64.so.2" "libc.so.6" "libm.so.6"])

(defn- prepare [e name]
  (p/packaged e (p/start-case e name)))

(defn- checked-actions [built row]
  (is (p/fixture-actions? built fixture-labels)
      (str row ": no target of the repository is in the build trace"))
  built)

(defn- candidate-run [e c tag labels row]
  (checked-actions (p/for-row row (fn [] (p/real-candidate e c tag [] labels build-ms))) row))

(defn- restored-build [e c tag labels row]
  (checked-actions (p/for-row row (fn [] (p/engine-build e c tag labels build-ms))) row))

(defn- succeeded [built row]
  (let [run (get built :run)]
    (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
    run))

(defn- publication [run row]
  (p/for-row row (fn [] (p/references run))))

(defn- request? [built]
  (some (fn [line] (starts-with? line "request ")) (split-lines (get built :trace))))

(defn- package-line [label ref]
  (str "package " label " " ref))

(defn- selected [refs label row]
  (let [ref (get-in refs [:packages label])]
    (is (some? ref) (str row ": no package reference for " label))
    ref))

(defn- candidate-ref [refs row]
  (let [ref (get refs :candidate)]
    (is (some? ref) (str row ": no candidate reference"))
    ref))

(defn- restored [built label]
  (let [[project target] (split label ":" 2)]
    (str (get built :out) "/" project "/" target)))

(defn- oracle-store [e c]
  (let [oracle (assoc c :store (str (get c :dir) "/oracle"))]
    (p/create-store e oracle)
    oracle))

(defn- blob-references [e oracle directory command row]
  (let [names (sort (into [command (str command "-real")] runtime))]
    (p/for-row row
      (fn []
        (mapv (fn [name]
                (first (split-lines (get (p/store-tool e ["put-blob" (get oracle :store)
                                                          (str directory "/" name)]) :stdout))))
              names)))))

(defn- node-lines [e c ref row]
  (p/for-row row (fn [] (p/node e c ref))))

(defn- program-node [label command directory]
  (into [["package" label "built" platform] ["command" (str directory command)]
         ["artifact" (str directory command)]]
        (concat (map (fn [file] ["beside" file]) (into [(str command "-real")] runtime))
                [["capability" "posix-shell" "/bin/sh"]])))

(defn- installation [e c ref objects target tree output row]
  (let [store (p/for-row row (fn [] (p/copy-closure e c objects (str (get c :dir) "/closure"))))]
    (p/for-row row (fn [] (p/store-tool e ["verify" store "check"])))
    (let [entries (p/for-row row (fn [] (p/listing e [(str store "/objects")])))]
      (is (= (count objects)
             (count (filter (fn [[_ kind]] (starts-with? kind "file ")) entries)))
          (str row ": the copy holds only the closure's objects")))
    (is (= objects (p/for-row row (fn [] (p/closure e store ref))))
        (str row ": the copy gives the same closure"))
    (p/keep-tree e store)
    (let [run (p/for-row row (fn [] (p/install e store ref target operation-ms)))]
      (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
      (is (= (str (apply str (map (fn [line] (str line "\n")) output)) "installed " ref "\n")
             (get run :stdout))
          (str row ": stdout names what was installed"))
      (let [mismatch (p/for-row row (fn [] (p/installed? e c target tree)))]
        (is (nil? mismatch) (str row ": " mismatch)))
      (is (p/kept? e store) (str row ": the copy is the same tree after")))))

(deftest first-candidate [case-engine log]
  (t/with-environment [e case-engine {} operation-ms]
    (let [c (prepare e "first")
          row "the last two lines name the package and candidate"
          cold (candidate-run e c "cold" [a] row)
          run (succeeded cold row)
          refs (publication run row)
          package (selected refs a row)
          ref (candidate-ref refs row)
          output [(package-line a package) (str "candidate " ref)]]
      (step log "cold"
        (is (request? cold) "the cold trace has a request line")
        (is (= output (get refs :lines)
               (vec (take-last 2 (split-lines (get run :stdout))))) row))
      (step log "control"
        (is (not (p/no-action? cold)) "control: a cold build made actions")
        (is (not (p/fixture-actions? cold #{b})) "control: the trace is not a build of the other fixture target"))
      (let [row "the references of the five files that the build restored"
            built (restored-build e c "restore" [a] row)
            directory (restored built a)
            oracle (oracle-store e c)
            tree (p/for-row row (fn [] (p/import e oracle directory)))
            objects (p/for-row row (fn [] (p/closure e (get c :store) ref)))]
        (step log "closure"
          (is (= 8 (count objects)) "eight lines in the first closure")
          (is (= (into [ref package tree] (blob-references e oracle directory "hlab-sample" row))
                 objects) row)
          (is (p/no-action? built) "the build made no action"))
        (step log "nodes"
          (is (= [["candidate" platform "r1"] ["named" a package]]
                 (node-lines e c ref "the candidate names A"))
              "the candidate names A, with the platform and revision")
          (is (= (conj (program-node a "hlab-sample" "") ["tree" tree])
                 (node-lines e c package "the package node holds its command and requirements"))
              "the package node holds its command and requirements"))
        (step log "warm"
          (let [row "a label given twice is one"
                warm (candidate-run e c "warm" [a a] row)]
            (is (= output (get (publication (succeeded warm row) row) :lines)) row)
            (is (p/no-action? warm) (str row ": no action"))))
        (step log "installed"
          (installation e c ref objects (str (get c :destination) "/root") tree [(first output)]
                        "a closure is all that an installation needs"))
        (step log "control"
          (let [row "control: an empty directory does not hold the installed tree"
                empty (str (get c :dir) "/empty")
                _ (p/for-row row (fn [] (p/box e ["mkdir" empty])))
                mismatch (p/for-row row (fn [] (p/installed? e c empty tree)))]
            (is (some? mismatch) row)))))))

(defn- write-b [e c directory requirements]
  (p/box e ["write" (str (get c :ws) "/system/sample-tool/package.sexp")
            (str "(ns package (:require [package.core :refer [defpackage]]))\n"
                 "(defpackage ^{:export :public} hlab-sample-tool\n"
                 "  {:build [{:target \"hlab-sample-tool\" :outputs :all :directory \"" directory
                 "\"}] :commands [\"hlab-sample-tool\"] :requires " requirements "})\n")]))

(deftest second-candidate [case-engine log]
  (t/with-environment [e case-engine {} operation-ms]
    (let [c (prepare e "second")
          row "a candidate names what was asked, and prints what it holds"
          first-refs (publication (succeeded (candidate-run e c "first" [a] row) row) row)
          first-package (selected first-refs a row)
          first-node (node-lines e c first-package row)
          refs (publication (succeeded (candidate-run e c "second" [b] row) row) row)
          ref (candidate-ref refs row)
          package (selected refs b row)
          output [(package-line b package) (package-line a first-package) (str "candidate " ref)]
          restoration (restored-build e c "restore" [a b] row)
          directory-a (restored restoration a)
          directory-b (restored restoration b)
          wrapped (str (get c :dir) "/wrapped")
          union (str (get c :dir) "/union")
          _ (p/box e ["mkdir" wrapped ";" "copy" directory-b (str wrapped "/hlab-sample-tool")
                       ";" "copy" directory-a union ";" "copy" directory-b (str union "/hlab-sample-tool")])
          oracle (oracle-store e c)
          tree-a (p/import e oracle directory-a)
          inner-b (p/import e oracle directory-b)
          tree-b (p/import e oracle wrapped)
          tree-union (p/import e oracle union)
          objects (p/closure e (get c :store) ref)]
      (step log row
        (is (= output (get refs :lines)) row)
        (is (= [["candidate" platform "r1"] ["named" b package]] (node-lines e c ref row)) row))
      (step log "the node of a package that is placed in a directory"
        (let [row "the node of a package that is placed in a directory"]
          (is (= (into (program-node b "hlab-sample-tool" "hlab-sample-tool/")
                       [["tree" tree-b] ["requires" a first-package]])
                 (node-lines e c package row)) row)))
      (step log "the closure shares what the two distributions share"
        (let [row "the closure shares what the two distributions share"
              files (distinct (concat (blob-references e oracle directory-a "hlab-sample" row)
                                      (blob-references e oracle directory-b "hlab-sample-tool" row)))]
          (is (= 13 (count objects)) "thirteen lines in the second closure")
          (is (= (sort (into [ref package first-package tree-a inner-b tree-b] files))
                 (sort objects)) row)))
      (step log "it repeats"
        (let [warm (candidate-run e c "warm" [b] "it repeats")]
            (is (= output (get (publication (succeeded warm "it repeats") "it repeats") :lines)) "it repeats")
          (is (p/no-action? warm) "it repeats: no action")))
      (step log "an installation of it is the union"
        (installation e c ref objects (str (get c :destination) "/root") tree-union (take 2 output)
                      "an installation of it is the union"))
      (step log "two packages asked together keep their own requirements"
        (let [row "two packages asked together keep their own requirements"
              _ (write-b e c "bin" "[]")
              joined (publication (succeeded (candidate-run e c "joined" [b a] row) row) row)
              joined-a (selected joined a row)
              joined-b (selected joined b row)]
          (is (= [["candidate" platform "r1"] ["named" b joined-b] ["named" a joined-a]]
                 (node-lines e c (candidate-ref joined row) row)) row)
          (is (= first-node (node-lines e c joined-a row)) (str row ": A has the same node"))
          (let [lines (node-lines e c joined-b row)
                expected (program-node b "hlab-sample-tool" "bin/")]
            (is (= expected (vec (butlast lines))) (str row ": B's own fields"))
            (is (= "tree" (first (last lines))) (str row ": B has no requires line"))))))))

(defn- private-empty? [e c row]
  (let [work (get c :private)]
    (= [[work "directory"]] (p/for-row row (fn [] (p/listing e [work]))))))

(deftest flat [case-engine log]
  (t/with-environment [e case-engine {} operation-ms]
    (let [c (prepare e "flat")
          store (get c :store)
          row "two packages of one root provide no path twice, equal bytes or not"]
      (succeeded (candidate-run e c "first" [a] row) row)
      (restored-build e c "both" [a b] row)
      (p/box e ["write" (str (get c :ws) "/system/sample-tool/package.sexp")
                (str "(ns package (:require [package.core :refer [defpackage flat]]))\n"
                     "(defpackage hlab-sample-tool {:build [(flat \"hlab-sample-tool\")]\n"
                     "  :commands [\"hlab-sample-tool\"] :requires [\"sample:hlab-sample\"]})\n")])
      (p/keep-tree e store)
      (let [built (candidate-run e c "flat" [b] row)
            run (get built :run)]
        (is (= 1 (get run :exit)) (str row ": status 1"))
        (is (= (str "error package packages " b " and " a " both provide ld-linux-x86-64.so.2\n")
               (get run :stderr)) row)
        (is (= [] (get (publication run row) :lines)) (str row ": nothing published on stdout"))
        (is (p/no-action? built) (str row ": no action"))
        (is (p/kept? e store) (str row ": the store is the same tree"))
        (is (private-empty? e c (str row ": PRIVATE is empty")) (str row ": PRIVATE is empty"))))))

(defn- other-project [e c placements]
  (let [dir (str (get c :ws) "/system/other")]
    (p/box e ["mkdir" dir ";" "write" (str dir "/build.sexp")
              "(ns build {:project \"other\" :product \"other\"})\n"
              ";" "write" (str dir "/package.sexp")
              (str "(ns package (:require [package.core :refer [defpackage flat]]))\n"
                   "(defpackage witness {:build " placements " :commands [] :requires []})\n")])))

(defn- quiet-reference [built row]
  (let [ref (candidate-ref (publication (succeeded built row) row) row)]
    (is (p/no-action? built) (str row ": no action"))
    ref))

(defn- closure-tree [e c ref row]
  (let [objects (p/for-row row (fn [] (p/closure e (get c :store) ref)))
        tree (nth objects 2 nil)]
    (is (and (string? tree) (starts-with? tree "tree,")) (str row ": the third line is a tree"))
    tree))

(deftest vocabulary [case-engine log]
  (t/with-environment [e case-engine {} operation-ms]
    (let [c (prepare e "vocabulary")
          ws (get c :ws)
          extra (str ws "/system/package-extra")
          layout (str extra "/modules/acceptance-layout.sexp")
          row "a module that changes and gives the same value changes nothing"
          original (candidate-ref (publication (succeeded (candidate-run e c "original" [a] row) row) row) row)
          original-tree (closure-tree e c original row)
          unrelated "a package that does not use the module does not change"]
      (other-project e c "[]")
      (let [before (quiet-reference (candidate-run e c "unrelated-before" ["other:witness"] unrelated) unrelated)]
        (p/box e ["mkdir" (str extra "/modules") ";" "write" (str extra "/build.sexp")
                  "(ns build {:project \"package-extra\" :product \"package\"})\n"
                  ";" "write" (str ws "/system/sample/package.sexp")
                  (str "(ns package (:require [package.core :refer [defpackage]]\n"
                       "                     [package.acceptance-layout :refer [layout]]))\n"
                       "(defpackage hlab-sample {:build [(layout \"hlab-sample\")]\n"
                       "  :commands [\"hlab-sample\"] :requires []})\n")])
        (for [[tag body] [["layout" "{:target target :directory \".\" :outputs :all}"]
                          ["equivalent" "(let [directory \".\"] {:outputs :all :directory directory :target target})"]
                          ["changed" "{:target target :directory \"bin\" :outputs :all}"]]]
          (step log tag
            (p/box e ["write" layout (str "(ns package.acceptance-layout {:export :public})\n"
                                         "(defn layout [target] " body ")\n")])
            (let [ref (quiet-reference (candidate-run e c tag [a] row) row)]
              (if (= "changed" tag)
                (do
                  (is (not= original ref) "a different layout gives another candidate")
                  (is (not= original-tree (closure-tree e c ref "a different layout gives another tree"))
                      "a different layout gives another tree"))
                (is (= original ref) row)))))
        (is (= before (quiet-reference (candidate-run e c "unrelated-after" ["other:witness"] unrelated) unrelated))
            unrelated)))))

(defn- snapshot [e c tag row]
  (let [dir (get c :dir)
        files
        (mapv (fn [verb]
                (let [path (str dir "/" tag "." verb)
                      run (p/for-row row
                            (fn [] (t/run e (assoc t/plain-fields :arguments
                                                   ["engine/hlab-build" verb "--config" (get c :build-config)
                                                    "--workspace" (get c :ws) "--emit" path])
                                          operation-ms)))]
                  (is (= 0 (get run :exit)) (str row ": " verb ": " (get run :stderr)))
                  (let [bytes (p/for-row row (fn [] (t/read-bytes e (p/relative c path) operation-ms)))]
                    (is (pos? (count bytes)) (str row ": " verb " emitted a file"))
                    bytes)))
              ["evaluate" "summarize"])]
    {:bundle (first files) :summary (second files)
     :build (restored-build e c tag [a] row)}))

(deftest package-files [case-engine log]
  (t/with-environment [e case-engine {} operation-ms]
    (let [c (prepare e "package-files")
          row "a package file is nothing to the engine"
          before (snapshot e c "with-packages" row)]
      (step log "remove the package files"
        (let [files (for [[path _] (p/listing e [(get c :ws)]) :when (ends-with? path "/package.sexp")]
                      path)]
          (is (= 2 (count files)) (str row ": there are two package files to remove"))
          (p/box e (into ["remove"] files))))
      (step log row
        (let [after (snapshot e c "without-packages" row)]
          (is (= (get before :bundle) (get after :bundle)) (str row ": same bundle bytes"))
          (is (= (get before :summary) (get after :summary)) (str row ": same summary bytes"))
          (is (p/no-action? (get after :build)) (str row ": no action"))
          (is (= "same\n" (get (p/for-row row
                                 (fn [] (p/box e ["same-tree" (get-in before [:build :out])
                                                  (get-in after [:build :out])]))) :stdout))
              (str row ": same restored trees"))
          (step log "control"
            (let [left (get-in before [:build :out])
                  right (get-in after [:build :out])
                  difference (str right "/extra")]
              (p/box e ["write" difference "fixture difference\n"])
              (is (= "only in B: extra\n" (get (p/box e ["same-tree" left right]) :stdout))
                  "control: a changed restored tree is reported as different"))))))))

(defn- long-platform [e c platform row]
  (let [ws (get c :ws)
        project (str ws "/system/long-platform")
        catalog (str ws "/toolchains.sexp")
        [before ocaml] (split (t/read-file e (p/relative c catalog) operation-ms) "(toolchain ocaml\n" 2)
        [host after] (split ocaml "  (target \"x86_64-unknown-linux-gnu\")\n" 2)]
    (is (some? after) (str row ": the OCaml catalog has its target"))
    (p/box e ["mkdir" project ";" "write" (str project "/sample.ml") "let () = print_endline \"platform witness\"\n"
              ";" "write" (str project "/build.sexp")
              (str "(ns build {:project \"long-platform\" :product \"long-platform\"}\n"
                   "  (:require [build.core :refer [deftarget]] [build.ocaml :refer [ocaml-binary]]))\n"
                   "(deftarget sample (ocaml-binary {:srcs [\"sample.ml\"] :links [] :flags []\n"
                   "  :stdlib-libraries [] :c-link-flags [] :output \"sample\" :distribution :none}))\n")
              ";" "write" (str project "/package.sexp")
              (str "(ns package (:require [package.core :refer [defpackage flat]]))\n"
                   "(defpackage sample {:build [(flat \"sample\")] :commands [] :requires []})\n")
              ";" "write" catalog (str before "(toolchain ocaml\n" host "  (target \"" platform "\")\n" after)])))

(deftest refused-by-the-engine [case-engine log]
  (t/with-environment [e case-engine {} operation-ms]
    (let [c (prepare e "refused-by-the-engine")
          store (get c :store)]
      (for [[tag target reason] [["private-target" "inner" "is not exported"]
                                 ["product-target" "shared" "has product visibility (sample, not other)"]]]
        (step log tag
          (other-project e c (str "[(flat \"sample:" target "\")]"))
          (let [row (str "sample:" target " " reason)
                _ (p/for-row (str row ": the store is the same tree") (fn [] (p/keep-tree e store)))
                built (candidate-run e c tag ["other:witness"] row)
                run (get built :run)]
            (is (= 1 (get run :exit)) (str row ": status 1"))
            (is (= (str "error graph consumer other: dependency " row "\n"
                        "error build hlab-build artifacts for project other exited with status 1\n")
                   (get run :stderr)) row)
            (is (= "" (get run :stdout)) (str row ": stdout is empty"))
            (is (p/no-action? built) (str row ": no action"))
            (let [store-row (str row ": the store is the same tree")
                  private-row (str row ": PRIVATE is empty")]
              (is (p/for-row store-row (fn [] (p/kept? e store))) store-row)
              (is (private-empty? e c private-row) private-row)))))
      (step log "long-platform"
        (let [row "a token that is valid for the engine reaches the package platform check"
              token (apply str (repeat 65 "x"))
              label "long-platform:sample"
              report (str (get c :dir) "/long.report")
              trace (str (get c :traces) "/long-engine")
              store-row (str row ": the store is the same tree")
              private-row (str row ": PRIVATE is empty")]
          (p/for-row row (fn [] (long-platform e c token row)))
          (let [run (t/run e (assoc t/plain-fields :arguments
                                    ["engine/hlab-build" "artifacts" "--config" (get c :build-config)
                                     "--workspace" (get c :ws) "--store" store
                                     "--index" (get c :index) "--scratch" (get c :scratch)
                                     "--trace" trace "--consumer" "long-platform" "--emit" report label])
                           build-ms)]
            (is (= 0 (get run :exit)) (str row ": the engine: " (get run :stderr)))
            (checked-actions {:run run :trace (t/read-file e (p/relative c trace) operation-ms)} row)
            (is (pos? (count (p/for-row row (fn [] (t/read-bytes e (p/relative c report) operation-ms)))))
                (str row ": the report is not empty")))
          (p/for-row store-row (fn [] (p/keep-tree e store)))
          (let [built (candidate-run e c "long-refused" [label] row)
                run (get built :run)]
            (is (= 1 (get run :exit)) (str row ": the candidate is refused"))
            (is (= (str "error package " label ": target " label
                        " was produced by toolchain ocaml for platform " token ", not " platform "\n")
                   (get run :stderr)) row)
            (is (p/no-action? built) (str row ": no action"))
            (is (p/for-row store-row (fn [] (p/kept? e store))) store-row)
            (is (private-empty? e c private-row) private-row)))))))
