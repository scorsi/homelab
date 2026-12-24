(ns build.installed-evaluates
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is testing]]
            [test.scenario :as t]))

(deftest installed-evaluates [host]
  (t/with-environment [e host {} operation-timeout-ms]
    (testing "installed engine evaluates"
      (t/succeeded
        (t/run e (assoc t/plain-fields :arguments
                        ["/bin/sh" "-c" "exec \"$PWD/installed/hlab-build\" evaluate --config \"$PWD/config\" --workspace \"$PWD/workspace\" --emit \"$PWD/installed.bundle\""])
               operation-timeout-ms)))
    (testing "built engine evaluates"
      (t/succeeded
        (t/run e (assoc t/plain-fields :arguments
                        ["/bin/sh" "-c" "exec \"$PWD/built/hlab-build\" evaluate --config \"$PWD/config\" --workspace \"$PWD/workspace\" --emit \"$PWD/built.bundle\""])
               operation-timeout-ms)))
    (testing "installed bundle matches built bundle byte for byte"
      (is (= (t/read-bytes e "built.bundle" operation-timeout-ms)
             (t/read-bytes e "installed.bundle" operation-timeout-ms))))))
