(ns build.case.ocaml-native
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first split split-lines starts-with? triml]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def app "ocaml-witness:program")
(def test-label "ocaml-witness:test")
(def bridge "ocaml-witness:bridge")
(def header-label "content-addressed-store:header")
(def archive-label "content-addressed-store:archive")
(def libraries [["support" "Types" "types"] ["clock" "Clock" "clock"] ["bridge" "Bridge" "bridge"]])
(def rust-archive "libcontent_addressed_store.a")
(def stub "c-stub-stub.o")
(def header "hlab-cas.h")
(def header-mount (str "work/_outputs/content_addressed_store/" header))
(def cold-labels [app test-label "ocaml-witness:support" "ocaml-witness:clock" bridge header-label archive-label])
(def order-phrase "\"Types\" referenced from \"Clock\"")
(def header-phrase "'hlab-cas.h' file not found")
(def inherited-phrase "bridge.ml: unknown OCaml module Types")

(defn- setup [e name]
  (let [c (k/pinned-toolchains e (k/start-case e name) ["rust" "ocaml"])
        project (str (get c :ws) "/system/ocaml-witness")]
    ; Only the new project's template is renamed; the checkout contains other fixtures.
    (k/box e ["overlay" (str k/fixtures "ocaml-native") (get c :ws)])
    (k/box e ["rename" (str project "/build.sexp.in") (str project "/build.sexp")])
    (k/create-store e c)
    (assoc c :project project :compiler (str (k/pinned-root e) "/ocaml/run.sh"))))

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- replace-text [e c path before after]
  (let [original (text e c path)
        changed (replace-first original before after)]
    (is (not= original changed) (str "the witness contains " before))
    (k/box e ["write" path changed])))

(defn- build [e c tag labels]
  (k/build e c tag [] labels k/build-timeout-ms))

(defn- successful [built tag]
  (is (= 0 (get-in built [:run :exit])) (str tag ": status 0: " (get-in built [:run :stderr])))
  built)

(defn- action-key [built verb label action]
  (k/key-of (get built :run) verb label action))

(defn- unit [built target file]
  (str (get built :out) "/ocaml-witness/" target "/" file))

(defn- stored-input [built target file]
  (str (get built :out) "/content-addressed-store/" target "/" file))

(defn- action [c] (str (get c :scratch) "/action"))
(defn- oracle [c file] (str (get c :dir) "/oracle/" file))

(defn- keep-oracle [e c file]
  (k/box e ["copy" (str (action c) "/out/" file) (oracle c file)]))

(defn- run-in [e c directory program arguments]
  (t/succeeded
    (t/run e {:arguments (into [program] arguments)
              :directory (k/relative c directory)
              :environment (k/action-environment e c) :input nil}
           k/build-timeout-ms)))

(defn- reproduce [e c mounts arguments]
  (t/succeeded (k/reproduce-in e c mounts (get c :compiler) arguments)))

(defn- reproduce-archives [e c cold]
  (k/box e ["mkdir" (oracle c "")])
  (reproduce e c [[(str (get c :project) "/stub.c") "work/stub.c"]
                  [(stored-input cold "header" header) header-mount]]
             ["--hlab-cc" "-c" "-O2" "-g0" "-Wall" "-Wextra" "-Werror"
              "-I" "work/_outputs/content_addressed_store" "-o" (str "out/" stub) "work/stub.c"])
  (keep-oracle e c stub)
  (for [[name role stem] libraries]
    (let [mount-dir (str "work/_units/" role "/")
          mounts (for [suffix [".cmx" ".o"] :let [file (str stem suffix)]]
                   [(unit cold name file) (str mount-dir file)])]
      (reproduce e c mounts ["-a" "-o" (str "out/" name ".cmxa") (str mount-dir stem ".cmx")])
      (when (= name "bridge")
        ; Append to the archive just produced, in the same action directory.
        (let [directory (action c)
              mount (str "work/_stubs/" stub)]
          (k/box e ["mkdir" (str directory "/work/_stubs")])
          (k/box e ["copy" (oracle c stub) (str directory "/" mount)])
          (run-in e c directory (get c :compiler) ["--hlab-ar" "r" "out/bridge.a" mount])))
      (for [suffix [".cmxa" ".a"]]
        (keep-oracle e c (str name suffix))))))

(defn- reproduce-link [e c cold stem role exe options]
  (let [source (str stem ".ml")
        unit-prefix (str "work/_units/" role "/" stem)
        archive-mounts (for [[name _ _] libraries suffix [".cmxa" ".a"]
                            :let [file (str name suffix)]]
                         [(oracle c file) (str "work/_outputs/" name "/" file)])
        archive-arguments (for [[name _ _] libraries]
                            (str "work/_outputs/" name "/" name ".cmxa"))]
    (reproduce e c [[(str (get c :project) "/" source) (str "work/" source)]
                    [(unit cold "bridge" "bridge.cmi") "work/_outputs/Bridge/bridge.cmi"]
                    [(unit cold "bridge" "bridge.cmx") "work/_outputs/Bridge/bridge.cmx"]
                    [(unit cold "clock" "clock.cmi") "work/_outputs/Clock/clock.cmi"]
                    [(unit cold "support" "types.cmi") "work/_outputs/Types/types.cmi"]]
               ["-c" "-S" "-I" "work/_outputs/Bridge" "-I" "work/_outputs/Clock"
                "-I" "work/_outputs/Types" "-o" (str "out/" stem ".cmx") (str "work/" source)])
    (for [suffix [".cmx" ".o"]] (keep-oracle e c (str stem suffix)))
    (let [rust-mount (str "work/_outputs/content_addressed_store/" rust-archive)
          mounts (into [[(stored-input cold "archive" rust-archive) rust-mount]
                        [(oracle c (str stem ".cmx")) (str unit-prefix ".cmx")]
                        [(oracle c (str stem ".o")) (str unit-prefix ".o")]]
                       archive-mounts)
          arguments (concat ["-ccopt" "-s" "-o" (str "out/" exe) "-I" "+unix" "unix.cmxa"]
                            archive-arguments [rust-mount (str unit-prefix ".cmx")]
                            ["-cclib" "-lunwind" "-cclib" "-lutil" "-cclib" "-lrt"
                             "-cclib" "-pthread" "-cclib" "-lm" "-cclib" "-ldl"]
                            options)]
      (reproduce e c mounts arguments)
      (keep-oracle e c exe))))

(defn- read-test [e c cold]
  (let [key (action-key cold "executed" test-label "link")
        _ (is (some? key) "test: the link key was executed")
        inspected (k/inspector e ["index-entry" (k/entry-path c key)])
        [key-line output checksum :as lines] (split-lines (get inspected :stdout))
        [verb name mode ref] (split (or output "") " " 4)
        [kind] (split (or ref "") "," 3)
        [checksum-word] (split (or checksum "") " " 2)
        read-name (str (get c :dir) "/read-test")]
    (is (and (= 3 (count lines)) (= (str "key " key) key-line) (= "checksum" checksum-word)
             (= ["output" "test" "executable" "blob"] [verb name mode kind]))
        "test: the entry has that key and one output, test, executable")
    ; Keep the binary stream on disk, without the scenario runner's captured-stream limit.
    (k/together e [["run" read-name operation-timeout-ms "--" "store-tool/cas-test-tool"
                    "read" (get c :store) ref]]
                (+ operation-timeout-ms operation-timeout-ms))
    (is (= "exited 0\n" (text e c (str read-name ".status")))
        (str "test: the object of the entry is read: " (text e c (str read-name ".err"))))
    (str read-name ".out")))

(defn- compare-file [e expected actual message]
  (is (k/same-bytes? e expected actual) message)
  true)

(defn- compare-streams [e c built tag]
  (for [stream ["stdout" "stderr"]]
    (compare-file e (oracle c stream) (unit built "test" stream)
                  (str tag ": " stream " has the bytes of the independent run"))))

(defn- run-witness [e c built]
  (get (run-in e c (get c :dir) (unit built "program" "witness") []) :stdout))

(defn- diagnostic-phrase? [tag stderr]
  ; Compiler stderr is a payload with line feeds escaped in the engine's diagnostic.
  (case tag
    "order" (some (fn [line] (starts-with? (triml line) order-phrase)) (split stderr "\\n"))
    "undeclared-header" (some (fn [line] (= header-phrase (second (split line ": fatal error: " 2))))
                              (split stderr "\\n"))
    "inherited-name" (= (str "error discovery " bridge " discover/modules.dep: " inherited-phrase "\n") stderr)))

(defn- change-last-byte [e original changed]
  (let [[[_ kind]] (k/listing e [original])
        [file mode size] (split kind " " 3)
        digits (codepoints (or size ""))
        _ (is (and (= [file mode] ["file" "executable"]) (seq digits)
                   (every? (fn [point] (<= 48 point 57)) digits))
              "control: the witness is an executable with a byte size")
        bytes (reduce (fn [n point] (+ (* n 10) (- point 48))) 0 digits)
        offset (str (dec bytes))]
    (is (> bytes 0) "control: the witness has a last byte")
    (k/box e ["copy" original changed])
    (k/box e ["patch" changed offset "00"])
    (when (k/same-bytes? e original changed)
      (k/box e ["patch" changed offset "01"]))))

(deftest native [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "cold: status 0" (fn [] (setup e "native")))
          project (get c :project)
          manifest (str project "/build.sexp")
          header-file (str (get c :ws) "/foundation/content-addressed-store/include/" header)
          cold
          (step log "cold"
            (k/with-row "cold: status 0; two ocaml-link requests and three ocaml-archive requests"
              (fn []
                ; The cold request includes the Rust archive with a pinned compiler.
                (let [built (successful (k/build e c "cold" [] cold-labels 180000) "cold")]
                  (is (= 2 (k/requests-of-kind built "ocaml-link")) "cold: two requests of kind ocaml-link")
                  (is (every? (fn [label] (some? (action-key built "executed" label "link"))) [app test-label])
                      "cold: one executable link for each target")
                  (is (= 3 (k/requests-of-kind built "ocaml-archive")) "cold: three requests of kind ocaml-archive")
                  (is (some? (action-key built "executed" bridge "ml-bridge")) "cold: BRIDGE ml-bridge executed")
                  built))))]
      (step log "archives"
        (k/with-row "archives: the archives have the bytes of the independent ones"
          (fn []
            (reproduce-archives e c cold)
            (let [comparisons (for [[name _ _] libraries suffix [".cmxa" ".a"] :let [file (str name suffix)]]
                                (compare-file e (oracle c file) (unit cold name file)
                                              (str "archives: " file " has the bytes of the independent one")))]
              (is (= 6 (count (filter true? comparisons))) "archives: six independent byte comparisons"))
            (is (not (k/present? e (unit cold "bridge" stub))) "archives: bridge/c-stub-stub.o is absent"))))
      (let [program-compared
            (step log "program"
              (k/with-row "program: witness has the bytes of the independent link"
                (fn []
                  (reproduce-link e c cold "program" "Program" "witness" [])
                  (let [compared (compare-file e (oracle c "witness") (unit cold "program" "witness")
                                               "program: witness has the bytes of the independent link")]
                    (is (= "ABI 5 (header 5); clock 42\n" (run-witness e c cold))
                        "program: it prints ABI 5 (header 5); clock 42")
                    compared))))]
        (step log "test"
          (k/with-row "test: the entry has one output, test, executable, with the bytes of the independent link"
            (fn []
              (reproduce-link e c cold "witness_test" "Witness_test" "test" ["-ccopt" "-Wl,--wrap=hlab_cas_abi_version"])
              (let [actual (read-test e c cold)
                    test-compared (compare-file e (oracle c "test") actual
                                                "test: the object has the bytes of the independent link")
                    directory (oracle c "run")
                    input (str directory "/expected.txt")]
                (is (= 2 (count (filter true? [program-compared test-compared])))
                    "test: two independent executable byte comparisons")
                (k/box e ["mkdir" directory])
                (k/box e ["copy" (str project "/expected.txt") input])
                (let [run (run-in e c directory (oracle c "test") [])]
                  (k/box e ["write" (oracle c "stdout") (get run :stdout)])
                  (k/box e ["write" (oracle c "stderr") (get run :stderr)]))
                (compare-streams e c cold "test")
                (is (not (k/present? e (unit cold "test" "test"))) "test: the internal executable is absent"))))))
      (step log "warm"
        (k/with-row "warm: no request"
          (fn []
            (let [built (successful (build e c "warm" [app test-label]) "warm")]
              (is (empty? (get built :requests)) "warm: no request")))))
      (step log "restorable"
        (k/with-row "restorable: status 0; no request; the independent executable and the same streams are restored"
          (fn []
            (replace-text e c manifest ":executable :internal" ":executable :restorable")
            (let [built (successful (build e c "restorable" [test-label]) "restorable")
                  executable (unit built "test" "test")
                  [[_ kind]] (k/listing e [executable])
                  [file mode] (split kind " " 3)]
              (is (empty? (get built :requests)) "restorable: no request")
              (compare-file e (oracle c "test") executable "restorable: test has the bytes of the independent link")
              (is (= ["file" "executable"] [file mode]) "restorable: the restored test is executable")
              (compare-streams e c built "restorable")))))
      (step log "test-input"
        (k/with-row "test-input: status 0; TEST link hit; one request, the run; no launch"
          (fn []
            (k/box e ["write" (str project "/expected.txt") "05\n"])
            (let [built (successful (build e c "test-input" [test-label]) "test-input")]
              (is (some? (action-key built "hit" test-label "link")) "test-input: TEST link hit")
              (is (= [1 1 0] [(count (get built :requests)) (k/requests-of-kind built "test-run") (get built :launches)])
                  "test-input: one request, the run; no launch")))))
      (step log "header-comment"
        (k/with-row "header-comment: status 0; one request, the stub; BRIDGE archive and APP link hit"
          (fn []
            (k/box e ["append" header-file "\n/* This comment does not affect the native object. */\n" "1"])
            (let [built (successful (build e c "header-comment" [app bridge]) "header-comment")
                  stub-key (action-key built "executed" bridge "stub-0")]
              (is (and (some? stub-key) (= [stub-key] (get built :requests))) "header-comment: one request, the stub")
              (is (some? (action-key built "hit" bridge "archive")) "header-comment: BRIDGE archive hit")
              (is (some? (action-key built "hit" app "link")) "header-comment: APP link hit")))))
      (let [changed-link
            (step log "header-byte"
              (k/with-row "header-byte: status 0; three requests; BRIDGE stub-0, BRIDGE archive and APP link executed"
                (fn []
                  (replace-text e c header-file "#define HLAB_CAS_ABI_VERSION 5u\n" "#define HLAB_CAS_ABI_VERSION 6u\n")
                  (let [built (successful (build e c "header-byte" [app bridge]) "header-byte")
                        keys [(action-key built "executed" bridge "stub-0") (action-key built "executed" bridge "archive")
                              (action-key built "executed" app "link")]]
                    (is (and (every? some? keys) (= 3 (count (get built :requests))))
                        "header-byte: three requests; BRIDGE stub-0, BRIDGE archive and APP link executed")
                    (is (= "ABI 5 (header 6); clock 42\n" (run-witness e c built))
                        "header-byte: the program prints ABI 5 (header 6); clock 42")
                    (last keys)))))
            order
            (step log "order"
              (k/with-row "order: status 1; one request; APP link failed under another key"
                (fn []
                  (replace-text e c manifest "[support clock bridge " "[clock support bridge ")
                  (let [built (build e c "order" [app])
                        stderr (get-in built [:run :stderr])
                        failed (action-key built "failed" app "link")]
                    (is (= 1 (get-in built [:run :exit])) "order: status 1")
                    (is (= 1 (count (get built :requests))) "order: one request")
                    (is (and (some? failed) (not= failed changed-link))
                        "order: APP link failed under a key that header-byte did not execute")
                    (is (diagnostic-phrase? "order" stderr) (str "order: standard error holds " order-phrase ": " stderr))
                    stderr))))
            undeclared
            (step log "undeclared-header"
              (k/with-row "undeclared-header: status 1; a header that is not linked is not found"
                (fn []
                  (let [original (text e c manifest)]
                    (try
                      (replace-text e c manifest "[clock \"content-addressed-store:header\"]" "[clock]")
                      (let [run (get (build e c "undeclared-header" [bridge]) :run)
                            stderr (get run :stderr)]
                        (is (= 1 (get run :exit)) "undeclared-header: status 1")
                        (is (diagnostic-phrase? "undeclared-header" stderr)
                            (str "undeclared-header: standard error holds " header-phrase ": " stderr))
                        stderr)
                      (finally (k/box e ["write" manifest original])))))))
            inherited
            (step log "inherited-name"
              (k/with-row "inherited-name: status 1; a forwarded interface is no name of the source"
                (fn []
                  (k/box e ["append" (str project "/bridge.ml") "\nlet undeclared = Types.answer\n" "1"])
                  (let [run (get (build e c "inherited-name" [bridge]) :run)
                        stderr (get run :stderr)]
                    (is (= 1 (get run :exit)) "inherited-name: status 1")
                    (is (diagnostic-phrase? "inherited-name" stderr)
                        (str "inherited-name: standard error holds " inherited-phrase ": " stderr))
                    stderr))))]
        ; The diagnostic controls use the other two actual refusals as their inputs.
        (step log "control"
          (k/with-row "control: the bytes differ; no phrase is found where it is not expected"
            (fn []
              (let [changed (oracle c "changed-witness")
                    refusals [["order" order] ["undeclared-header" undeclared] ["inherited-name" inherited]]]
                (change-last-byte e (unit cold "program" "witness") changed)
                (is (not (k/same-bytes? e (oracle c "witness") changed)) "control: the bytes differ")
                (for [[tag _] refusals [other stderr] refusals :when (not= tag other)]
                  (is (not (diagnostic-phrase? tag stderr))
                      (str "control: the phrase of " tag " is not found in " other)))))))))))

(deftest wrap-symbols [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "wrap-symbols: status 1; evaluation-invalid; no request" (fn [] (setup e "wrap-symbols")))
          manifest (str (get c :project) "/build.sexp")
          original (text e c manifest)
          field "     :wrap-symbols [\"hlab_cas_abi_version\"]\n"]
      (for [[tag replacement] [["missing" ""]
                               ["duplicate" "     :wrap-symbols [\"symbol\" \"symbol\"]\n"]
                               ["punctuation" "     :wrap-symbols [\"symbol,--other-option\" \"symbol;exit\"]\n"]]]
        (step log tag
          (k/with-row (str "wrap-symbols: " tag ": status 1; evaluation-invalid; no request")
            (fn []
              (let [changed (replace-first original field replacement)]
                (is (not= original changed) "wrap-symbols: the witness has the field to edit")
                (k/box e ["write" manifest changed])
                (let [built (build e c (str "wrap-" tag) [test-label])
                      run (get built :run)]
                  (is (= 1 (get run :exit)) (str "wrap-symbols: " tag ": status 1"))
                  (is (= "evaluation-invalid" (k/error-code run)) (str "wrap-symbols: " tag ": evaluation-invalid"))
                  (is (empty? (get built :requests)) (str "wrap-symbols: " tag ": no request")))))))))))
