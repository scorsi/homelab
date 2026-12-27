(ns build.case.ocaml-compilation
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [replace-first split starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def library "ocaml-witness:library")
(def peer "ocaml-witness:peer")
(def targets [library peer])
(def extensions [".cmi" ".cmx" ".o"])
(def mismatch "does not match the interface \"work/a.cmi\"")

; [SOURCE mounts arguments outputs]. The oracle builds its own prerequisite artifacts.
(def oracle-compiles
  [["peer.ml" []
    ["-c" "-S" "-o" "out/peer.cmx" "work/peer.ml"]
    ["peer.cmi" "peer.cmx" "peer.o"]]
   ["internal/types.ml" []
    ["-c" "-S" "-o" "out/types.cmx" "work/internal/types.ml"]
    ["types.cmi" "types.cmx" "types.o"]]
   ["a.mli" [["types.cmi" "work/_outputs/Types/types.cmi"]]
    ["-c" "-I" "work/_outputs/Types" "-o" "out/a.cmi" "work/a.mli"]
    ["a.cmi"]]
   ["a.ml" [["a.cmi" "work/a.cmi"] ["types.cmi" "work/_outputs/Types/types.cmi"]
            ["types.cmx" "work/_outputs/Types/types.cmx"]]
    ["-c" "-S" "-intf-suffix" ".cmi" "-I" "work" "-I" "work/_outputs/Types"
     "-o" "out/a.cmx" "work/a.ml"]
    ["a.cmx" "a.o"]]
   ["b.ml" [["a.cmi" "work/_outputs/A/a.cmi"] ["a.cmx" "work/_outputs/A/a.cmx"]
            ["peer.cmi" "work/_outputs/Peer/peer.cmi"] ["peer.cmx" "work/_outputs/Peer/peer.cmx"]
            ["types.cmi" "work/_outputs/Types/types.cmi"]]
    ["-c" "-S" "-I" "work/_outputs/A" "-I" "work/_outputs/Peer" "-I" "work/_outputs/Types"
     "-o" "out/b.cmx" "work/b.ml"]
    ["b.cmi" "b.cmx" "b.o"]]
   ["c.ml" [["a.cmi" "work/_outputs/A/a.cmi"]
            ["b.cmi" "work/_outputs/B/b.cmi"] ["b.cmx" "work/_outputs/B/b.cmx"]
            ["peer.cmi" "work/_outputs/Peer/peer.cmi"] ["types.cmi" "work/_outputs/Types/types.cmi"]]
    ["-c" "-S" "-I" "+unix" "-I" "work/_outputs/A" "-I" "work/_outputs/B"
     "-I" "work/_outputs/Peer" "-I" "work/_outputs/Types" "-o" "out/c.cmx" "work/c.ml"]
    ["c.cmi" "c.cmx" "c.o"]]])

(defn- replace-source [e c file before after]
  (let [path (str (get c :project) "/" file)
        original (t/read-file e (k/relative c path) operation-timeout-ms)
        changed (replace-first original before after)]
    (is (not= original changed) (str "the witness contains " before))
    (k/box e ["write" path changed])))

(defn- build [e c tag labels]
  (k/build e c tag [] labels k/build-timeout-ms))

(defn- good-build [e c tag labels]
  (let [built (build e c tag labels)]
    (is (= 0 (get-in built [:run :exit])) (str tag ": status 0: " (get-in built [:run :stderr])))
    built))

(defn- executed [built tag actions requests]
  (is (= actions (k/executed-of built library)) (str tag ": L executed " actions " in that order"))
  (is (= requests (count (get built :requests))) (str tag ": " requests " requests")))

(defn- action-key [built verb action]
  (k/key-of (get built :run) verb library action))

(defn- output-reference [built tag file]
  (let [reference (k/reference-of built library file)]
    (is (some? reference) (str tag ": the report has a reference for " file))
    reference))

(defn- references [built tag files]
  (mapv (fn [file] (output-reference built tag file)) files))

(defn- built-file [built target file]
  (str (get built :out) "/ocaml-witness/" target "/" file))

(defn- compile-oracle [e c artifacts]
  (let [compiler (str (k/pinned-root e) "/ocaml/run.sh")
        out (str (get c :scratch) "/action/out/")]
    (k/box e ["mkdir" artifacts])
    (for [[source mounts arguments outputs] oracle-compiles]
      (let [mounts (into [[(str (get c :project) "/" source) (str "work/" source)]]
                         (map (fn [[file destination]] [(str artifacts "/" file) destination]) mounts))]
        (t/succeeded (k/reproduce-in e c mounts compiler arguments))
        (for [file outputs]
          (k/box e ["copy" (str out file) (str artifacts "/" file)]))))))

(defn- mismatch? [stderr]
  (let [prefix (str "Error: The implementation \"work/a.ml\" " mismatch ":")]
    ; The engine embeds compiler stderr in its diagnostic with line feeds escaped.
    (some (fn [line] (starts-with? line prefix)) (split stderr "\\n"))))

(deftest witness [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "cold: status 0" (fn [] (k/ocaml-witness e "witness")))
          project (get c :project)
          artifacts (str (get c :dir) "/oracle/artifacts")
          labels [library]
          cold
          (step log "cold"
            (k/with-row "cold: status 0; ten requests: two scans, six compilations, two archives"
              (fn []
                (let [built (good-build e c "cold" targets)]
                  (executed built "cold" ["discover" "ml-types" "mli-a" "ml-a" "ml-b" "ml-c" "archive"] 10)
                  (is (= 2 (k/requests-of-kind built "ocaml-depend")) "cold: two scans")
                  (is (= ["discover" "ml-peer" "archive"] (k/executed-of built peer))
                      "cold: PEER contributes one scan, one compilation and one archive")
                  built))))]
      (step log "oracle"
        (k/with-row "oracle: the file of the build has the bytes of the independent one"
          (fn []
            (compile-oracle e c artifacts)
            (let [compared
                  (for [stem ["peer" "types" "a" "b" "c"] extension extensions]
                    (let [file (str stem extension)
                          target (if (= stem "peer") "peer" "library")]
                      (is (k/same-bytes? e (str artifacts "/" file) (built-file cold target file))
                          (str "oracle: the file of the build has the bytes of the independent one: " file))
                      file))]
              (is (= 15 (count compared)) "oracle: fifteen comparisons of the independent files"))
            (is (not (k/present? e (built-file cold "library" "a.s"))) "oracle: library/a.s is absent"))))
      (step log "control"
        (k/with-row "control: the bytes differ; the phrase is not found"
          (fn []
            (let [original (built-file cold "library" "a.cmx")
                  changed (str (get c :dir) "/changed.cmx")
                  hex (t/read-bytes e (k/relative c original) operation-timeout-ms)
                  offset (dec (quot (count hex) 2))
                  last-byte (subs hex (* 2 offset))]
              (k/box e ["copy" original changed])
              (k/box e ["patch" changed (str offset) (if (= last-byte "00") "01" "00")])
              (is (not (k/same-bytes? e (str artifacts "/a.cmx") changed)) "control: the bytes differ"))
            (is (not (mismatch? (get-in cold [:run :stderr]))) "control: the phrase is not found")
            (is (= 0 (k/requests-of-kind cold "test-run")) "control: a library build makes no test-run request"))))
      (step log "warm"
        (k/with-row "warm: status 0; no request"
          (fn []
            (let [built (good-build e c "warm" targets)]
              (is (empty? (get built :requests)) "warm: no request")))))
      (let [folded
            (step log "folded"
              (k/with-row "folded: status 0; L executed discover, ml-a; two requests"
                (fn []
                  (replace-source e c "a.ml" "(1+0)" "(2-1)")
                  (let [built (good-build e c "folded" labels)
                        key (action-key built "executed" "ml-a")
                        files ["a.cmx" "a.o"]]
                    (executed built "folded" ["discover" "ml-a"] 2)
                    (is (some? (action-key built "hit" "mli-a")) "folded: mli-a hit")
                    (is (and (some? key) (not= key (action-key cold "executed" "ml-a")))
                        "folded: ml-a has another key than in cold")
                    (is (= (references built "folded" files) (references cold "folded" files))
                        "folded: the references of a.cmx and of a.o are those of cold")
                    built))))
            inline
            (step log "inline"
              (k/with-row "inline: status 0; L executed discover, ml-a, ml-b, ml-c, archive; five requests"
                (fn []
                  (replace-source e c "a.ml" "(2-1)" "(2+1)")
                  (let [built (good-build e c "inline" labels)]
                    (executed built "inline" ["discover" "ml-a" "ml-b" "ml-c" "archive"] 5)
                    (is (some? (action-key built "hit" "mli-a")) "inline: mli-a hit")
                    (for [file ["a.cmx" "a.o" "b.o"]]
                      (is (not= (output-reference built "inline" file) (output-reference folded "inline" file))
                          (str "inline: the reference of " file " is another than in folded")))
                    (is (= (output-reference built "inline" "a.cmi") (output-reference folded "inline" "a.cmi"))
                        "inline: the reference of a.cmi is the same")
                    built))))
            interface
            (step log "interface"
              (k/with-row "interface: status 0; L executed discover, mli-a, ml-a, ml-b, ml-c, archive; six requests"
                (fn []
                  (k/box e ["append" (str project "/a.mli") "val marker : int\n" "1"])
                  (let [built (good-build e c "interface" labels)]
                    (executed built "interface" ["discover" "mli-a" "ml-a" "ml-b" "ml-c" "archive"] 6)
                    (is (not= (output-reference built "interface" "a.cmi") (output-reference inline "interface" "a.cmi"))
                        "interface: the reference of a.cmi is another")
                    (is (some? (action-key built "hit" "ml-types")) "interface: ml-types hit")
                    built))))]
        (step log "comment"
          (k/with-row "comment: status 0; L executed discover, mli-a; two requests"
            (fn []
              (k/box e ["append" (str project "/a.mli") "\n(* Trailing comment; no signature locations change. *)\n" "1"])
              (let [built (good-build e c "comment" labels)]
                (executed built "comment" ["discover" "mli-a"] 2)
                (is (= (output-reference built "comment" "a.cmi") (output-reference interface "comment" "a.cmi"))
                    "comment: the reference of a.cmi is that of interface"))))))
      (let [opaque
            (step log "opaque"
              (k/with-row "opaque: status 0"
                (fn []
                  (replace-source e c "build.sexp" ":links [peer] :flags []" ":links [peer] :flags [\"-opaque\"]")
                  (good-build e c "opaque" labels))))]
        (step log "opaque-body"
          (k/with-row "opaque-body: status 0; L executed discover, ml-a, archive; three requests"
            (fn []
              (replace-source e c "a.ml" "(2+1)" "(2+2)")
              (let [built (good-build e c "opaque-body" labels)]
                (executed built "opaque-body" ["discover" "ml-a" "archive"] 3)
                (is (not= (output-reference built "opaque-body" "a.o") (output-reference opaque "opaque-body" "a.o"))
                    "opaque-body: the reference of a.o is another than in opaque"))))))
      (step log "external-native"
        (k/with-row "external-native: status 0; L executed ml-b, archive; five requests"
          (fn []
            (replace-source e c "peer.ml" "let x = 2" "let x = 3")
            (executed (good-build e c "external-native" labels) "external-native" ["ml-b" "archive"] 5))))
      (step log "external-opaque"
        (k/with-row "external-opaque: status 0"
          (fn []
            (replace-source e c "build.sexp" ":srcs [\"peer.ml\"] :links [] :flags []"
                            ":srcs [\"peer.ml\"] :links [] :flags [\"-opaque\"]")
            (good-build e c "external-opaque" labels))))
      (step log "external-opaque-body"
        (k/with-row "external-opaque-body: status 0; L executed nothing; three requests"
          (fn []
            (replace-source e c "peer.ml" "let x = 3" "let x = 4")
            (executed (good-build e c "external-opaque-body" labels) "external-opaque-body" [] 3))))
      (step log "incompatible"
        (k/with-row "incompatible: status 1; the interface compiled apart is enforced"
          (fn []
            (replace-source e c "a.ml" "let marker = 7" "let marker = false")
            (let [built (build e c "incompatible" labels)
                  run (get built :run)
                  out (get built :out)]
              (is (= 1 (get run :exit)) "incompatible: status 1")
              (is (mismatch? (get run :stderr)) (str "incompatible: standard error holds " mismatch "\n" (get run :stderr)))
              (is (contains? #{[[out "absent"]] [[out "directory"]]} (k/listing e [out]))
                  "incompatible: nothing under its output"))))))))

(def cycle-manifest
  (str "(ns build {:project \"ocaml-witness\" :product \"ocaml-witness\"}\n"
       "  (:require [build.core :refer [deftarget]] [build.ocaml :refer [ocaml-library]]))\n"
       "(deftarget library\n"
       "  (ocaml-library {:archive \"library\" :c-stubs [] :c-flags []\n"
       "                  :srcs [\"b.ml\" \"b.mli\" \"c.ml\" \"c.mli\"]\n"
       "                  :links [] :flags [] :stdlib-libraries []}))\n"))

(deftest native-cycle [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (step log "native-cycle"
      (k/with-row "native-cycle: status 1; interfaces do not hide a cycle of implementations"
        (fn []
          (let [c (k/ocaml-witness e "native-cycle")
                project (get c :project)]
            (for [[file content] [["build.sexp" cycle-manifest]
                                    ["b.mli" "val x : unit -> int\n"] ["c.mli" "val x : unit -> int\n"]
                                    ["b.ml" "let x () = C.x ()\n"] ["c.ml" "let x () = B.x ()\n"]]]
              (k/box e ["write" (str project "/" file) content]))
            (let [built (build e c "native-cycle" [library])
                  run (get built :run)]
              (is (= 1 (get run :exit)) "native-cycle: status 1")
              (is (= (str "error discovery " library
                          " discover/modules.dep: OCaml module dependency cycle: b.ml -> c.ml -> b.ml\n")
                     (get run :stderr))
                  "native-cycle: the line names the cycle b.ml -> c.ml -> b.ml")
              (executed built "native-cycle" ["discover"] 1))))))))
