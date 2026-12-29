(ns package.case.vectors
  (:require [package.cases :refer [box operation-timeout-ms root tool]]
            [sexp-lang.string :refer [ends-with? split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def committed "repo/system/package-manager/tests/vectors/")

(deftest vectors [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (box e ["mkdir" (str (root e) "/vectors")])
    (tool e ["vectors" (str (root e) "/vectors")])
    (for [[file lines] [["accepted.tsv" 15] ["refused.tsv" 53]]]
      (step log file
        (let [written (str "vectors/" file)
              ; The comparison is named, so that a failure does not print the two files.
              same (= (t/read-bytes e (str committed file) operation-timeout-ms)
                      (t/read-bytes e written operation-timeout-ms))
              text (t/read-file e written operation-timeout-ms)]
          (is same
              (str "the tool writes the committed " file " byte for byte"))
          (is (ends-with? text "\n") (str file " ends in LF"))
          (is (= lines (count (split-lines text)))
              (str file " has " lines " lines")))))))
