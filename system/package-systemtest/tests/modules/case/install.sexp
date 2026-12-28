(ns package.case.install
  (:require [package.cases :refer [box candidate create-store diagnostic-line? empty-package-case
                                   engine-not-started for-row import install installed? keep-tree
                                   kept? listing object-path operation-timeout-ms path-of-length
                                   references refused-before-writing relative root start-case
                                   store-tool tool untouched-engine]]
            [sexp-lang.string :refer [split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def package-label "build-cli:hlab-build")

(defn- prepare [e name]
  (let [c (start-case e name)
        store (get c :store)
        f (str (get c :dir) "/F")
        plain (str f "/first")
        executable (str f "/hlab-build")
        _ (create-store e c)
        _ (box e ["mkdir" f ";" "write" plain "first\n" ";" "mode" "644" plain
                  ";" "write" executable "#!/bin/true\n" ";" "mode" "755" executable])
        tree (import e c f)
        refs (split-lines (get (tool e ["candidate" store "valid" tree]) :stdout))]
    (is (= 2 (count refs)) "the valid fixture gives its candidate and package references")
    (assoc c :tree tree :candidate (first refs) :package (second refs) :executable executable)))

(defn- install-at [e c target row]
  (for-row row (fn [] (install e (get c :store) (get c :candidate) target operation-timeout-ms))))

(defn- whole? [e c target row]
  (let [mismatch (for-row row (fn [] (installed? e c target (get c :tree))))]
    (is (nil? mismatch) (str row (when mismatch (str ": " mismatch))))))

(defn- empty-directory? [e path row]
  (= [[path "directory"]] (for-row row (fn [] (listing e [path])))))

(deftest modes [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "modes")
          target (str (get c :destination) "/root")
          store (get c :store)]
      (keep-tree e store)
      (step log "the installation says what it installed"
        (let [run (install-at e c target "the installation says what it installed")]
          (is (= 0 (get run :exit)) (str "the installation says what it installed: " (get run :stderr)))
          (is (= (str "package " package-label " " (get c :package) "\n"
                      "installed " (get c :candidate) "\n")
                 (get run :stdout))
              "the installation says what it installed")))
      (whole? e c target "the root is the tree, with the documented modes")
      (is (for-row "an installation reads the store and writes nothing there" (fn [] (kept? e store)))
          "an installation reads the store and writes nothing there")
      (step log "control"
        (let [other (str (get c :dir) "/other")
              _ (box e ["mkdir" other])
              tree (import e c other)
              reference (for-row "control: installed? names the reference"
                          (fn [] (installed? e c target tree)))]
          (is (= (str "tree reference: expected " tree ", found " (get c :tree)) reference)
              "control: installed? names the reference")
          (for [[name expected wrong] [["first" "0444" "0644"] ["hlab-build" "0555" "0755"]]]
            (let [path (str target "/" name)
                  row (str "control: installed? names the mode of " name)]
              (for-row row (fn [] (box e ["mode" wrong path])))
              (try
                (is (= (str "mode of " path ": expected " expected ", found " wrong)
                       (for-row row (fn [] (installed? e c target (get c :tree)))))
                    row)
                (finally (for-row row (fn [] (box e ["mode" expected path]))))))))))))

(deftest empty-install [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (empty-package-case e "empty"
              (str "(defpackage zeta-runtime {:build [] :commands [] :requires []})\n"
                   "(defpackage alpha-runtime {:build [] :commands [] :requires []})\n"
                   "(defpackage ref-order {:build [] :commands [] :requires [zeta-runtime alpha-runtime]})\n"))
          engine (untouched-engine e c)
          parent (str (get c :dir) "/empty-install")
          target (str parent "/root")
          row "installing only empty packages publishes an empty root with mode 0555"
          prepared (for-row row (fn [] (candidate e c engine [] ["build-engine:ref-order"]
                                                    operation-timeout-ms)))]
      (is (= 0 (get prepared :exit)) (str row ": candidate: " (get prepared :stderr)))
      (engine-not-started e c)
      (let [ref (get (references prepared) :candidate)
            _ (box e ["mkdir" parent])
            run (install-at e (assoc c :candidate ref) target row)]
        (is (= 0 (get run :exit)) (str row ": install: " (get run :stderr)))
        (is (= [[parent "directory"] [target "directory"]]
               (for-row row (fn [] (listing e [parent]))))
            (str row ": the parent holds root and nothing else"))
        (is (= (str target " 0555\n")
               (get (for-row row (fn [] (box e ["modes" target]))) :stdout))
            row)))))

(deftest existing [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "existing")
          target (str (get c :destination) "/root")
          row "an existing installation is not replaced"
          before (install-at e c target row)]
      (is (= 0 (get before :exit)) (str row ": first installation succeeds"))
      (let [again (install-at e c target row)]
        (is (= 1 (get again :exit)) (str row ": second installation is refused"))
        (is (= (str "error install " target " exists\n") (get again :stderr)) row)
        (whole? e c target row)))))

(defn- capture-install [e c verb target row]
  (let [capture (str (get c :dir) "/" verb)
        run (for-row row
              (fn []
                (t/run e (assoc t/plain-fields :arguments
                                ["box/box" verb capture "--" (str (root e) "/packager/hlab-package")
                                 "install" "--store" (get c :store) "--candidate" (get c :candidate)
                                 "--root" target ";" "wait" capture (str operation-timeout-ms)])
                       (* 2 operation-timeout-ms))))
        read (fn [suffix]
               (for-row row (fn [] (t/read-file e (relative c (str capture suffix)) operation-timeout-ms))))]
    (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
    (is (= "exited 1\n" (read ".status")) (str row ": exited with status 1"))
    {:stderr (read ".err")}))

(deftest output [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "output")
          parent (get c :destination)]
      (step log "start-full"
        (let [target (str parent "/full-root")
              row "the failure to say so follows the publication"
              run (capture-install e c "start-full" target row)]
          (is (diagnostic-line? run "error system " "No space left on device")
              (str row ": one line reporting No space left on device"))
          (whole? e c target "the root is whole")
          (is (for-row row (fn [] (= (into [[parent "directory"]] (listing e [target]))
                                      (listing e [parent]))))
              (str row ": destination holds the root alone"))))
      (step log "start-closed"
        (let [target (str parent "/closed-root")
              run (capture-install e c "start-closed" target "start-closed: the root is whole")]
          (is (= "error system Broken pipe\n" (get run :stderr)) "start-closed: error system Broken pipe")
          (whole? e c target "start-closed: the root is whole"))))))

(defn- traced-install [e c tag store target diagnostic row]
  (refused-before-writing e c tag ["install" "--store" store "--candidate" (get c :candidate)
                                   "--root" target]
                          1 diagnostic row))

(deftest inside-store [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "inside-store")
          store (get c :store)
          dir (get c :dir)
          destination-alias (str dir "/destination-alias")
          store-alias (str dir "/store-alias")
          row "install rejects a destination in the store, including either path supplied through a symlink"]
      (box e ["link" (str store "/objects") destination-alias ";" "link" store store-alias])
      (keep-tree e store)
      (for [[tag given-store target] [["direct" store (str store "/root")]
                                      ["destination-alias" store (str destination-alias "/root")]
                                      ["store-alias" store-alias (str store "/objects/root")]]]
        (step log tag
          (traced-install e c tag given-store target
                          (str "error install " target " is inside the store " given-store "\n") row)
          (is (= [[target "absent"]] (for-row row (fn [] (listing e [target]))))
              (str row ": nothing is at ROOT, a link included"))))
      (is (for-row row (fn [] (kept? e store))) (str row ": the store is the same tree")))))

(defn- long-parent [e c tag length row]
  (let [base (str (get c :dir) "/" tag)
        parent (path-of-length base length)
        capture (str base ".path")
        actual (for-row row
                 (fn []
                   (box e ["write" capture parent])
                   (quot (count (t/read-bytes e (relative c capture) operation-timeout-ms)) 2)))]
    (is (= length actual) (str row ": the whole absolute parent has " length " bytes"))
    (for-row row (fn [] (box e ["mkdir" parent])))
    parent))

(defn- long-refusal [e c tag target parent row]
  (traced-install e c tag (get c :store) target (str "error install " target ": File name too long\n") row)
  (is (empty-directory? e parent row) (str row ": the parent is empty")))

(deftest long-paths [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e "long-paths")
          dir (get c :dir)
          leaf (apply str (repeat 229 "l"))
          allowed "the staging path has the 4,084 bytes that the bound allows"
          refused "both excessive staging bounds refuse before writing"
          short-parent (str dir "/leaf-refused")
          long-refused (long-parent e c "long-refused" 4054 refused)]
      (step log "allowed"
        (let [parent (long-parent e c "long-allowed" 4053 allowed)
              target (str parent "/root")
              run (install-at e c target allowed)]
          (is (= 4084 (+ 4053 (count "/.root.hlab-package-work.XXXXXX"))) allowed)
          (is (= 0 (get run :exit)) (str allowed ": " (get run :stderr)))
          (whole? e c target allowed)
          (step log "control"
            (is (not (empty-directory? e parent allowed))
                "control: a parent holding the successful installation is not empty"))))
      (step log "leaf"
        (let [row "the 229-byte leaf is usable"
              target (str dir "/" leaf)
              run (install-at e c target row)]
          (is (= 229 (count leaf)) row)
          (is (= 0 (get run :exit)) (str row ": " (get run :stderr)))
          (whole? e c target row)))
      (step log "too-long"
        (box e ["mkdir" short-parent])
        (long-refusal e c "long-leaf" (str short-parent "/" leaf "l") short-parent refused)
        (long-refusal e c "long-stage" (str long-refused "/root") long-refused refused))
      (step log "resolved"
        (let [alias (str dir "/long-link")
              row "the bound is of the path once its links are followed"]
          (box e ["link" long-refused alias])
          (long-refusal e c "resolved" (str alias "/root") long-refused row)))
      (step log "failure"
        (let [row "what was written before the failure is removed, under the longest parent too"
              store (get c :store)
              broken (str dir "/broken")
              blob (first (split-lines (get (store-tool e ["put-blob" store (get c :executable)]) :stdout)))
              parent (long-parent e c "long-failed" 4053 row)
              _ (box e ["copy" store broken ";" "remove" (object-path (assoc c :store broken) blob)])
              run (install-at e (assoc c :store broken) (str parent "/root") row)]
          (is (= 1 (get run :exit)) (str row ": status 1"))
          (is (= "" (get run :stdout)) (str row ": stdout is empty"))
          (is (diagnostic-line? run "error store "
                                (str "missing " blob " at \"hlab-build\" of package " package-label))
              (str row ": the missing last blob is named"))
          (is (empty-directory? e parent row) (str row ": the parent is empty")))))))
