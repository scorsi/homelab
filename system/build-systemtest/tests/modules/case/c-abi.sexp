(ns build.case.c-abi
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [join split starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def caller "content-addressed-store:caller")

(defn- build [e c tag]
  (k/build e c tag [] [caller] k/program-build-ms))

(defn- diagnostic? [run expected]
  (= expected (k/diagnostic run)))

(defn- refusal [e c tag diagnostic message]
  (let [{:keys [run requests out]} (build e c tag)]
    (is (= 1 (get run :exit)) (str tag ": status 1: " (get run :stderr)))
    (is (diagnostic? run diagnostic) (str message ": " (get run :stderr)))
    (is (= [] requests) (str tag ": no request"))
    (is (contains? #{[[out "absent"]] [[out "directory"]]} (k/listing e [out]))
        (str tag ": nothing under its output"))
    run))

(deftest c-abi [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/pinned-toolchains e (k/start-case e "c-abi") ["rust" "c"])
          manifest (str (get c :ws) "/foundation/content-addressed-store/build.sexp")]
      (k/create-store e c)
      (step log "cold"
        (let [{:keys [run requests out]} (build e c "cold")
              executable (str out "/content-addressed-store/caller/test")]
          (is (= 0 (get run :exit)) (str "cold: status 0 without an OCaml toolchain: " (get run :stderr)))
          (is (= 3 (count requests)) "cold: three requests: the Rust archive, the C compilation and link, the run")
          (is (and (k/key-of run "executed" "content-addressed-store:archive" "compile")
                   (k/key-of run "executed" caller "compile")
                   (k/key-of run "executed" caller "run"))
              "cold: the Rust archive, the C compilation and link, and the run executed")
          (is (starts-with? (second (first (k/listing e [executable]))) "file executable ")
              "cold: cold.out/content-addressed-store/caller/test is executable")))
      (step log "warm"
        (let [{:keys [run requests]} (build e c "warm")]
          (is (= 0 (get run :exit)) (str "warm: status 0: " (get run :stderr)))
          (is (= [] requests) "warm: no request")))
      (let [original (split (t/read-file e (k/relative c manifest) operation-timeout-ms) "\n" -1)
            sites (filterv (fn [i] (= "  (c-test" (nth original i))) (range (count original)))]
        (is (= 1 (count sites)) "the store's build file has one c-test form")
        (let [form (first sites)
              line (inc form)
              fields (nth original line)
              prefix "    {"
              location (str manifest ":" line)
              toolchain-diagnostic (str "error evaluation-invalid " location ":3: c-test: unknown field :toolchain")
              obsolete-diagnostic (str "error evaluation-analysis " location ":4: unresolved symbol: c-object")
              _ (is (starts-with? fields prefix) "the first line of the c-test map follows the rule name")
              toolchain-run (step log "toolchain-field"
                              (k/box e ["write" manifest
                                        (join "\n" (assoc original line
                                                         (str prefix ":toolchain :ocaml "
                                                              (subs fields (count prefix)))))])
                              (refusal e c "toolchain-field" toolchain-diagnostic
                                "toolchain-field: c-test: unknown field :toolchain: no target chooses its toolchain"))
              obsolete-run (step log "old-rule"
                             (k/box e ["write" manifest (join "\n" (assoc original form "  (c-object"))])
                             (refusal e c "old-rule" obsolete-diagnostic
                               "old-rule: unresolved symbol: c-object"))]
          (step log "control"
            (is (not (diagnostic? obsolete-run toolchain-diagnostic))
                "control: the search does not find the toolchain-field diagnostic in old-rule stderr")
            (is (not (diagnostic? toolchain-run obsolete-diagnostic))
                "control: the search does not find the old-rule diagnostic in toolchain-field stderr")))))))
