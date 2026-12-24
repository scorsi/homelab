(ns build.fresh-environments
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is testing]]
            [test.scenario :as t]))

(deftest fresh-environments [box]
  (t/with-environment [first-start box {} operation-timeout-ms]
    (testing "write state and change the first start's fixture"
      (t/succeeded
        (t/run first-start
               (assoc t/plain-fields :arguments
                      ["/bin/sh" "-ec" "printf '%s\\n' 'written in first' > state/written.txt; printf '%s\\n' 'changed fixture' > state/fixture.txt"])
               operation-timeout-ms))
      (is (= "written in first\n" (t/read-file first-start "state/written.txt" operation-timeout-ms)))
      (is (= "changed fixture\n" (t/read-file first-start "state/fixture.txt" operation-timeout-ms))))
    (testing "the second start has the original contents"
      (t/with-environment [second-start box {} operation-timeout-ms]
        (is (thrown? :test/no-file (t/read-file second-start "state/written.txt" operation-timeout-ms)))
        (is (= "original fixture\n" (t/read-file second-start "state/fixture.txt" operation-timeout-ms)))
        (t/succeeded
          (t/run second-start
                 (assoc t/plain-fields :arguments
                        ["/bin/sh" "-ec" "printf '%s\\n' 'written in second' > state/second.txt"])
                 operation-timeout-ms))
        (is (= "written in second\n" (t/read-file second-start "state/second.txt" operation-timeout-ms)))
        (is (thrown? :test/no-file (t/read-file first-start "state/second.txt" operation-timeout-ms)))))
    (testing "the third start receives the first start's state"
      (t/with-environment [third-start box {"received" (t/directory first-start "state")} operation-timeout-ms]
        (is (= "written in first\n" (t/read-file third-start "received/written.txt" operation-timeout-ms)))
        (is (= "changed fixture\n" (t/read-file third-start "received/fixture.txt" operation-timeout-ms)))
        (t/succeeded
          (t/run third-start
                 (assoc t/plain-fields :arguments
                        ["/bin/sh" "-ec" "printf '%s\\n' 'changed received fixture' > received/fixture.txt"])
                 operation-timeout-ms))
        (is (= "changed received fixture\n" (t/read-file third-start "received/fixture.txt" operation-timeout-ms)))
        (is (= "changed fixture\n" (t/read-file first-start "state/fixture.txt" operation-timeout-ms)))))))
