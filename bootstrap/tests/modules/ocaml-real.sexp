(ns bootstrap.ocaml-real
  (:require [bootstrap.cases :refer [box command-timeout-ms]]
            [bootstrap.zig-real :refer [bootstrap checked-run command contained executable? real-case]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(deftest program [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (real-case e)
          work (get c :work)
          fetched "the fetch passes and leaves the launcher"
          program "the compiler makes a program that runs with nothing"
          result (bootstrap e c "fetch" [work "ocaml-x86_64-linux" "zig-x86_64-linux"]
                            command-timeout-ms)]
      (is (= 0 (get result :exit)) fetched)
      (let [launcher (str (checked-run e c result ["zig" "ocaml"]) "/ocaml/run.sh")
            output (str work "/hello")]
        (is (executable? e launcher) fetched)
        (box e ["copy" (str (get c :fixtures) "/real/hello.ml") (str work "/hello.ml")])
        (let [compile (command e c (get c :environment) [launcher "-o" "hello" "hello.ml"]
                               command-timeout-ms)]
          (is (= 0 (get compile :exit)) program)
          (is (executable? e output) program))
        (let [result (command e c {} [output] command-timeout-ms)]
          (is (= 0 (get result :exit)) program)
          (is (= "Hello, OCaml!\n" (get result :stdout)) program)))
      (contained e c))))
