(ns build.case.links
  (:require [build.cases :refer [box build build-timeout-ms create-store error-code stand-in-toolchain
                                 start-case write-config]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(defn- target-form [name rule root links]
  (str "(deftarget " name "\n"
       "  (" rule " {:edition \"2024\" :optimize \"0\" :crate \"l_" name "\" :flags []"
       " :features [] :cfgs [] :root \"" root "\" :srcs [\"" root "\"] :links [" links "]"
       (if (= rule "rust-binary") (str " :output \"" name "\"") "")
       (if (= rule "rust-test") " :run-srcs []" "")
       "}))\n"))

; A project l whose l:user, of the rule user-rule, links l:dep, of the rule dep-rule.
(defn- link-project [e c dep-rule user-rule]
  (let [project (str (get c :ws) "/foundation/l")
        rules (if (= dep-rule user-rule) dep-rule (str dep-rule " " user-rule))]
    (box e ["mkdir" project])
    (box e ["write" (str project "/build.sexp")
            (str "(ns build {:project \"l\" :product \"l\"}\n"
                 "  (:require [build.core :refer [deftarget]] [build.rust :refer [" rules "]]))\n"
                 (target-form "dep" dep-rule "dep.rs" "")
                 (target-form "user" user-rule "main.rs" "dep"))])
    (box e ["write" (str project "/dep.rs") "pub fn dep() {}\n"])
    (box e ["write" (str project "/main.rs") "fn main() {}\n"])))

; Each pair has a case of its own.
(defn- build-pair [e dep-rule user-rule]
  (let [c (start-case e (str dep-rule "-by-" user-rule))]
    (link-project e c dep-rule user-rule)
    (stand-in-toolchain e c [])
    (write-config e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                       :namespaces :fixture :toolchain-root (get c :toolchain)})
    (create-store e c)
    (build e c "b1" [] ["l:user"] build-timeout-ms)))

(deftest refused [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[dep-rule user-rule] [["rust-binary" "rust-binary"]
                                ["rust-test" "rust-binary"]
                                ["rust-staticlib" "rust-library"]
                                ["rust-staticlib" "rust-staticlib"]]]
      (let [pair (str dep-rule " linked by " user-rule)]
        (step log pair
          (let [b (build-pair e dep-rule user-rule)
                run (get b :run)]
            (is (= 1 (get run :exit))
                (str pair ": the build of l:user exits with status 1: " (get run :stderr)))
            (is (= "graph" (error-code run))
                (str pair ": a graph error: " (get run :stderr)))
            (is (= [] (get b :requests)) (str pair ": no request"))))))))

(deftest allowed [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (for [[dep-rule user-rule] [["rust-library" "rust-binary"]
                                ["rust-staticlib" "rust-binary"]
                                ["rust-library" "rust-staticlib"]
                                ["rust-library" "rust-library"]]]
      (let [pair (str dep-rule " linked by " user-rule)]
        (step log pair
          (let [run (get (build-pair e dep-rule user-rule) :run)]
            (is (= 0 (get run :exit)) (str pair ": status 0: " (get run :stderr)))))))))
