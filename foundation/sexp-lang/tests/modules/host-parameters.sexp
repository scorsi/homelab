(ns sexp-lang.host-parameters
  (:require [sexp-lang.string :refer [ends-with? includes? join split starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(def ^:private operation-timeout-ms 15000)
(def ^:private project "repo/foundation/sexp-lang/")

(defn- without-frame-indent [line]
  (let [indent (count (take-while (fn [c] (contains? #{32 9} c)) (codepoints line)))
        text (subs line indent)]
    (if (or (starts-with? text "in ") (starts-with? text "expanding "))
      text
      line)))

(defn- mask-non-function-message [line]
  ; Only the generic non-function message is unspecified. A parameter refusal must still fail.
  (let [prefix "FAIL sexp-lang.walk-test/invalid: "
        suffix " at tests/modules/walk-test.sexp:3:51"]
    (if (and (starts-with? line prefix)
             (ends-with? line suffix)
             (> (count line) (+ (count prefix) (count suffix)))
             (not (includes? line ": the test has parameters, which this host does not hand:")))
      (str prefix "MESSAGE" suffix)
      line)))

(defn- comparison [case-name report]
  ; Preserve line endings, including any extra blank lines or missing final LF.
  (let [lines (mapv without-frame-indent (split report "\n" -1))]
    (join "\n" (if (= "not-a-function" case-name)
                  (mapv mask-non-function-message lines)
                  lines))))

(defn- check-case [host case-name status]
  (t/with-environment [e host {} operation-timeout-ms]
    (let [fixture (str project "tests/host-parameters/" case-name "/")
          setup ["box/box" "mkdir" "case/modules" "case/tests/modules"
                 ";" "copy" (str project "modules/core.sexp") "case/modules/core.sexp"
                 ";" "copy" (str project "modules/test.sexp") "case/modules/test.sexp"
                 ";" "copy" (str project "modules/walk.sexp") "case/modules/walk.sexp"
                 ";" "copy" (str fixture "walk-test.sexp") "case/tests/modules/walk-test.sexp"]]
      (t/succeeded
        (t/run e (assoc t/plain-fields :arguments setup) operation-timeout-ms))
      (let [result (t/run e (assoc t/plain-fields :arguments ["../walk/test"] :directory "case")
                          operation-timeout-ms)
            report (get result :stdout)
            expected (t/read-file e (str fixture "expected") operation-timeout-ms)]
        (is (= status (get result :exit))
            (str "the status of the host is " status "; got " (pr-str (get result :exit))
                 ", signal " (pr-str (get result :signal))))
        (is (= "" (get result :stderr)) "the host's standard error is empty")
        (is (string? report) "the whole host report is available as text")
        (let [actual (comparison case-name report)]
          (is (= expected actual) "the whole report matches the expected lines"))))))

(deftest pure [host]
  (check-case host "pure" 0))

(deftest parameters [host]
  (check-case host "parameters" 1))

(deftest one-parameter [host]
  (check-case host "one-parameter" 1))

(deftest first-arglist [host]
  (check-case host "first-arglist" 1))

(deftest vector-arglists [host]
  (check-case host "vector-arglists" 0))

(deftest vector-arglists-call [host]
  (check-case host "vector-arglists-call" 1))

(deftest false-test-marker [host]
  (check-case host "false-test-marker" 0))

(deftest kernel-only [host]
  (check-case host "kernel-only" 0))

(deftest kernel-only-call [host]
  (check-case host "kernel-only-call" 1))

(deftest not-a-function [host]
  (check-case host "not-a-function" 1))
