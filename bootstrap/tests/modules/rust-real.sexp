(ns bootstrap.rust-real
  (:require [bootstrap.cases :refer [box command-timeout-ms]]
            [bootstrap.zig-real :refer [bootstrap checked-run command contained executable? real-case]]
            [sexp-lang.string :refer [split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(deftest program-and-test [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (real-case e)
          work (get c :work)
          fetched "the fetch passes and leaves the launcher"
          result (bootstrap e c "fetch" [work "rust-x86_64-linux" "zig-x86_64-linux"]
                            command-timeout-ms)]
      (is (= 0 (get result :exit)) fetched)
      (let [launcher (str (checked-run e c result ["zig" "rust"]) "/rust/run.sh")
            source (str work "/hello.rs")]
        (is (executable? e launcher) fetched)
        (box e ["copy" (str (get c :fixtures) "/real/hello.rs") source])
        (for [[flag name row succeeds?]
              [["--crate-type=bin" "hello-bin" "the compiler makes a program that runs with nothing"
                (fn [stdout] (= "Hello, Rust!\n" stdout))]
               ["--test" "hello-test" "and a test that passes"
                (fn [stdout]
                  (some (fn [line] (starts-with? line "test result: ok. 1 passed"))
                        (split-lines stdout)))]]]
          (let [output (str work "/" name)
                compile (command e c (get c :environment)
                                 [launcher "--edition=2024" "--target=x86_64-unknown-linux-gnu"
                                  flag source "-o" output]
                                 command-timeout-ms)]
            (is (= 0 (get compile :exit)) row)
            (is (executable? e output) row)
            (let [result (command e c {} [output] command-timeout-ms)
                  stdout (get result :stdout)]
              (is (= 0 (get result :exit)) row)
              (is (and (string? stdout) (succeeds? stdout)) row)))))
      (contained e c))))
