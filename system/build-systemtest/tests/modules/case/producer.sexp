(ns build.case.producer
  (:require [build.cases :refer [add-fixture box build build-timeout-ms create-store inspector
                                 key-of listing relative reproduce stand-in-toolchain start-case
                                 write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [split split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["chain:app" "chain:gen" "chain:other"])

; The arguments that execution.md gives the compilation of chain:gen.
(def gen-arguments
  ["--edition=2024" "--crate-name=chain_gen" "--crate-type=staticlib"
   "--target=x86_64-unknown-linux-gnu" "-Copt-level=2" "gen.rs" "-o" "../out/libchain_gen.a"])

(defn prepare [e]
  (let [c (start-case e "producer")]
    (add-fixture e c "producer")
    (stand-in-toolchain e c [])
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (create-store e c)
    c))

(defn build-all [e c tag]
  (build e c tag [] labels build-timeout-ms))

(defn exited [b]
  (get (get b :run) :exit))

(defn errors-of [b]
  (get (get b :run) :stderr))

(defn key-in [b verb label]
  (key-of (get b :run) verb label "compile"))

; The path that the store gives the blob of the bytes of a file (the store's docs/store.md): its hash
; is the one that the test tool gives these bytes, and its size the one that the box lists.
(defn blob-object [e c path]
  (let [text (t/read-file e (relative c path) operation-timeout-ms)
        kind (second (first (listing e [path])))
        size (last (split kind " "))
        hashed (t/succeeded
                 (t/run e {:arguments ["store-tool/cas-test-tool" "hash-blob"]
                           :directory "." :environment {} :input text}
                        operation-timeout-ms))
        id (first (split-lines (get hashed :stdout)))
        digest (last (split id ":"))]
    (is (= (str "file plain " size) kind) (str "the size of the input is listed: " kind))
    (str (get c :store) "/objects/blob/" (subs digest 0 2) "/" id)))

(defn present? [e path]
  (not= "absent" (second (first (listing e [path])))))

(deftest producer [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (prepare e)
          chain (str (get c :ws) "/foundation/chain")
          other (str chain "/other.rs")
          library "/chain/gen/libchain_gen.a"
          b1 (step log "cold"
               (let [b1 (build-all e c "b1")]
                 (is (= 0 (exited b1)) (str "cold: status 0: " (errors-of b1)))
                 (is (= 3 (count (get b1 :requests))) "cold: three requests")
                 (let [app (t/run e {:arguments [(str (get b1 :out) "/chain/app/app")]
                                     :directory "." :environment {} :input nil}
                                  operation-timeout-ms)]
                   (is (= 0 (get app :exit)) (str "cold: the program exits with status 0: " app)))
                 (t/succeeded (reproduce e c :uncounted chain ["gen.rs"] gen-arguments))
                 (is (= "same\n"
                        (get (inspector e ["same" (str (get c :scratch) "/action/out/libchain_gen.a")
                                           (str (get b1 :out) library)])
                             :stdout))
                     "cold: the library of the build has the bytes of the independent one")
                 b1))]
      (step log "producer-changed"
        (box e ["append" (str chain "/gen.rs") "// comment\n" "1"])
        (let [b2 (build-all e c "b2")
              before (key-in b1 "executed" "chain:gen")
              after (key-in b2 "executed" "chain:gen")]
          (is (= 0 (exited b2)) (str "producer-changed: status 0: " (errors-of b2)))
          (is (= 1 (count (get b2 :requests))) "producer-changed: one request")
          (is (and (some? before) (some? after) (not= before after))
              "producer-changed: chain:gen executed under another key")
          (is (= "same\n"
                 (get (inspector e ["same" (str (get b1 :out) library) (str (get b2 :out) library)])
                      :stdout))
              "producer-changed: with the same output bytes")
          (is (and (some? (key-in b2 "hit" "chain:app")) (some? (key-in b2 "hit" "chain:other")))
              "producer-changed: chain:app and chain:other hit")))
      (step log "hit-stores-nothing"
        (let [object (blob-object e c other)]
          (is (present? e object) "hit-stores-nothing: the object of other.rs was there")
          (box e ["remove" object])
          (let [b2b (build-all e c "b2b")]
            (is (= 0 (exited b2b)) (str "hit-stores-nothing: status 0: " (errors-of b2b)))
            (is (= [] (get b2b :requests)) "hit-stores-nothing: no request")
            (is (not (present? e object))
                "hit-stores-nothing: the object is still absent"))))
      (step log "miss-stores-first"
        (box e ["append" other "// comment\n" "1"])
        (let [b2c (build-all e c "b2c")]
          (is (= 0 (exited b2c)) (str "miss-stores-first: status 0: " (errors-of b2c)))
          (is (= 1 (count (get b2c :requests))) "miss-stores-first: one request")
          (is (some? (key-in b2c "executed" "chain:other"))
              "miss-stores-first: chain:other executed")
          (is (present? e (blob-object e c other))
              "miss-stores-first: the object of the new bytes is in the store")))
      (step log "runner-changed"
        (stand-in-toolchain e c ["# another launcher"])
        (let [b3 (build-all e c "b3")]
          (is (= 0 (exited b3)) (str "runner-changed: status 0: " (errors-of b3)))
          (is (= 3 (count (get b3 :requests)))
              "runner-changed: three requests: the launcher is part of every key"))))))
