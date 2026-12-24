(ns build.distribution
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? includes? split-lines]]
            [sexp-lang.test :refer [deftest is testing]]
            [test.scenario :as t]))

(defn initialized? [lines path-suffix]
  (some (fn [line]
          (and (includes? line "calling init: /")
               (ends-with? line path-suffix)))
        lines))

(deftest distribution [moved incomplete]
  (testing "the moved bundle runs with its original arguments and bundled libraries"
    (t/with-environment [e moved {} operation-timeout-ms]
      (let [result (t/succeeded
                     (t/run e (merge t/plain-fields
                                     {:arguments ["moved bundle :;/witness" "two words" ""]
                                      :environment {"LD_DEBUG" "libs"}})
                            operation-timeout-ms))
            lines (split-lines (get result :stderr))]
        (is (= "argv0: moved bundle :;/witness\nargument 1: \"two words\"\nargument 2: \"\"\n"
               (get result :stdout)))
        (is (initialized? lines "/moved bundle :;/libc.so.6"))
        (is (initialized? lines "/moved bundle :;/libm.so.6")))))
  (testing "the incomplete bundle refuses to start"
    (t/with-environment [e incomplete {} operation-timeout-ms]
      (let [result (t/run e (assoc t/plain-fields :arguments ["bundle/witness"]) operation-timeout-ms)]
        (is (= 1 (get result :exit)))
        (is (= "" (get result :stdout)))
        (is (= "bundle/witness: missing distribution file: libm.so.6\n" (get result :stderr)))))))
