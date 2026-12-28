(ns bootstrap.chain
  (:require [bootstrap.cases :refer [box command-timeout-ms]]
            [bootstrap.zig-real :refer [bootstrap checked-run command contained executable? kind
                                        real-case]]
            [sexp-lang.string :refer [split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(defn- nonempty? [e path]
  (let [entry (kind e path)]
    (and (string? entry) (starts-with? entry "file ")
         (pos? (parse-number (last (split entry " ")))))))

(deftest engine-zero [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (real-case e)
          root (get c :root)
          work (get c :work)
          passed "the chain passes"
          products "it says where the library and the engine are, and they are there"
          toolchains "the launchers and the policy of the C runtime are there"
          clean "the run directory holds no cache and no tool of a later stage"
          standalone "the engine runs with nothing of the bootstrap"
          workspace (str root "/workspace")
          config (str root "/config")
          bundle (str root "/bundle")]
      (box e ["copy" (get c :repo) workspace])
      (let [result (bootstrap e c "build" [work "zig-x86_64-linux" "rust-x86_64-linux"
                                          "ocaml-x86_64-linux"]
                              5400000)]
        (is (= 0 (get result :exit)) passed)
        (let [run (checked-run e c result ["zig" "rust" "ocaml"])
              library (str run "/libcontent_addressed_store.a")
              engine (str run "/build-engine/hlab-build")
              policy (str run "/glibc-runtime/env.sh")
              lines (into #{} (split-lines (get result :stdout)))]
          (is (and (contains? lines (str "Content-addressed store library: " library))
                   (contains? lines (str "Build engine: " engine))
                   (nonempty? e library)
                   (executable? e engine))
              products)
          (is (and (contains? lines (str "glibc runtime policy: " policy))
                   (nonempty? e policy)
                   (every? (fn [path] (executable? e (str run "/" path)))
                           ["zig/run.sh" "zig/c-run.sh" "rust/run.sh" "ocaml/run.sh"]))
              toolchains)
          (is (every? (fn [path] (= "absent" (kind e (str run "/" path))))
                      ["cas-test-tool" "zig/global-cache" "zig/local-cache" "zig/.zig-cache"
                       ".zig-cache" ".rust-work" "zig/home" "zig/tmp" "rust/home" "rust/tmp"
                       "ocaml/home" "ocaml/tmp"])
              clean)
          (box e ["write" config (str "build-engine-config 3\n"
                                      "eval-time-limit-ms 60000\n"
                                      "eval-memory-limit-bytes 1073741824\n"
                                      "eval-depth-limit 10000\n"
                                      "language-library foundation/sexp-lang\n")])
          (let [evaluation (command e c {} [engine "evaluate" "--config" config
                                            "--workspace" workspace "--emit" bundle]
                                    command-timeout-ms)]
            (is (= 0 (get evaluation :exit)) standalone)
            (is (nonempty? e bundle) standalone))))
      (contained e c))))
