(ns package.case.package-declarations
  "Package declarations and candidate publication without building an engine."
  (:require [package.cases :refer [box candidate candidate-arguments create-store for-row keep-tree kept?
                                    listing node operation-timeout-ms references relative root
                                    stand-in-engine start-case untouched-engine write-configs]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def witness "build-engine:witness")
(def holder "build-engine:ref-order")
(def alpha "build-engine:alpha-runtime")
(def zeta "build-engine:zeta-runtime")
(def declaration "(ns package (:require [package.core :refer [defpackage]]))\n")
(def ordered-packages
  (str "(defpackage zeta-runtime {:build [] :commands [] :requires []})\n"
       "(defpackage alpha-runtime {:build [] :commands [] :requires []})\n"
       "(defpackage ref-order {:build [] :commands [] :requires [zeta-runtime alpha-runtime]})\n"))

(defn- prepare [e name]
  (let [c (start-case e name)]
    (create-store e c)
    (write-configs e c)
    c))

(defn- write-package [e body]
  (let [path (str (root e) "/repo/system/build-engine/package.sexp")]
    (box e ["write" path (str declaration body)])
    path))

(defn- engine-was-not-started [e c]
  (let [seen (str (get c :dir) "/seen")]
    (is (= [[seen "absent"]] (listing e [seen])) "the engine was not started")))

(defn- private-empty? [e c]
  (let [work (get c :private)]
    (= [[work "directory"]] (listing e [work]))))

(defn- node-for-row [e c ref row]
  (try (node e c ref)
       (catch :default error
         (is false (str row ": cannot read node " ref ": " (ex-message error))))))

(deftest macro-error [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "macro-error")
          store (get c :store)
          path (write-package e "(defpackage witness\n  {:build [] :commands [\"witness\"] :requires []})\n")
          engine (untouched-engine e c)
          row "a refusal of the native is reported at the call of the macro"
          store-row (str row ": the store is the same tree")
          private-row (str row ": PRIVATE is empty")
          _ (for-row store-row (fn [] (keep-tree e store)))
          run (candidate e c engine [] [witness] operation-timeout-ms)]
      (step log row
        (is (= 1 (get run :exit)) (str row ": status 1"))
        (engine-was-not-started e c)
        (is (= (str "error evaluation-invalid " path ":2:1: witness: field :commands: "
                    "command witness of a built package does not start with hlab-\n"
                    "  in package (" path ":2:1)\n"
                    "  expanding defpackage (" path ":2:1)\n"
                    "  evaluating " path "\n")
               (get run :stderr))
            row)
        (is (for-row store-row (fn [] (kept? e store))) store-row)
        (is (for-row private-row (fn [] (private-empty? e c))) private-row)))))

(deftest own-mark [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "own-mark")
          _ (write-package e (str "(defpackage ^{:package/package false} witness"
                                 " {:build [] :commands [] :requires []})\n"))
          engine (untouched-engine e c)
          row "the mark that defpackage sets comes after the metadata that was written"
          run (candidate e c engine [] [witness] operation-timeout-ms)]
      (step log row
        (is (= 0 (get run :exit)) (str row ": status 0: " (get run :stderr)))
        (engine-was-not-started e c)
        (let [refs (references run)
              ref (get-in refs [:packages witness])]
          (is (some? ref) (str row ": the package line has the witness reference"))
          (is (= ["package" witness "built" "x86_64-unknown-linux-gnu"]
                 (first (node-for-row e c ref row)))
              row))))))

(deftest reference-order [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "reference-order")
          _ (write-package e ordered-packages)
          engine (untouched-engine e c)
          run (candidate e c engine [] [holder] operation-timeout-ms)]
      (step log "a package without build needs no engine"
        (is (= 0 (get run :exit)) (str "a package without build needs no engine: " (get run :stderr)))
        (engine-was-not-started e c))
      (let [packages (get (references run) :packages)
            a (get packages alpha)
            z (get packages zeta)
            node-row "each required package has a node of its own"
            order-row "the references of a node follow the bytewise order of the labels, not that of the declaration"]
        (step log node-row
          (is (and (some? a) (some? z) (not= a z)) node-row)
          (for [[label ref] [[alpha a] [zeta z]]]
            (is (= ["package" label "built" "x86_64-unknown-linux-gnu"]
                   (first (node-for-row e c ref node-row)))
                (str node-row ": " label))))
        (step log order-row
          (let [lines (node-for-row e c (get packages holder) order-row)]
            (is (= [["requires" alpha a] ["requires" zeta z]]
                   (filterv (fn [fields] (= "requires" (first fields))) lines))
                order-row)))))))

(deftest refused-plan [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "refused-plan")
          store (get c :store)
          engine (stand-in-engine e c ["report empty-outputs" "exit 0"])
          row "a report that the handoff takes and the layout refuses publishes nothing"]
      (keep-tree e store)
      (step log row
        (let [run (candidate e c engine [] ["build-cli:hlab-build"] operation-timeout-ms)]
          (is (= 1 (get run :exit)) (str row ": status 1"))
          (is (= (str "error package build-cli:hlab-build: command hlab-build"
                      " is no executable file of the package tree\n")
                 (get run :stderr))
              (str row ": the layout diagnostic"))
          (is (= "" (get run :stdout)) (str row ": stdout is empty"))
          (is (kept? e store) row)
          (is (private-empty? e c) (str row ": PRIVATE is empty")))))))

(deftest output [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "output")
          store (get c :store)
          _ (write-package e ordered-packages)
          engine (untouched-engine e c)]
      (for [[verb reason] [["start-full" "No space left on device"] ["start-closed" "Broken pipe"]]]
        (let [capture (str (get c :dir) "/" verb)
              work (get c :private)
              command (candidate-arguments c engine verb work [holder])]
          (keep-tree e store)
          (step log "a standard output that fails is a failure"
            (let [box-run (t/run e
                                 (assoc t/plain-fields :arguments
                                        (into (into ["box/box" verb capture "--"
                                                     (str (root e) "/packager/hlab-package")] command)
                                              [";" "wait" capture (str operation-timeout-ms)]))
                                 (* 2 operation-timeout-ms))
                  read (fn [suffix]
                         (try (t/read-file e (relative c (str capture suffix)) operation-timeout-ms)
                              (catch :default error
                                (is false (str "a standard output that fails is a failure: "
                                               capture suffix ": " (ex-message error))))))]
              (is (= 0 (get box-run :exit))
                  (str "a standard output that fails is a failure: " (get box-run :stderr)))
              (is (= "exited 1\n" (read ".status")) "a standard output that fails is a failure: status 1")
              (is (= (str "error system " reason "\n") (read ".err"))
                  "a standard output that fails is a failure: exact diagnostic")))
          (step log "it fails after the candidate is in the store"
            (is (not (kept? e store)) "it fails after the candidate is in the store")
            (is (private-empty? e c) "it fails after the candidate is in the store: PRIVATE is empty"))
          (step log "preparing it again finds everything"
            (keep-tree e store)
            (let [run (candidate e c engine ["--revision" verb] [holder] operation-timeout-ms)]
              (is (= 0 (get run :exit)) (str "preparing it again finds everything: " (get run :stderr)))
              (is (some? (get (references run) :candidate))
                  "preparing it again finds everything: the candidate reference is present")
              (is (kept? e store) "preparing it again finds everything: the store is the same tree")))))
      (engine-was-not-started e c))))
