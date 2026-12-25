(ns build.fresh-environments
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is testing]]
            [test.scenario :as t]))

(defn print-files [started paths]
  (t/succeeded
    (t/run started
           (assoc t/plain-fields :arguments
                  (into ["/bin/sh" "-ec"
                         (str "for path do "
                              "if [ -e \"$path\" ]; then IFS= read -r line < \"$path\"; "
                              "else line=absent; fi; "
                              "printf '%s: %s\\n' \"$path\" \"$line\"; done")
                         "sh"]
                        paths))
           operation-timeout-ms)))

(deftest fresh-environments [box]
  (t/with-environment [first-start box {} operation-timeout-ms]
    (testing "write state and change the first start's fixture"
      (t/succeeded
        (t/run first-start
               (assoc t/plain-fields :arguments
                      ["/bin/sh" "-ec" "printf '%s\\n' 'written in first' > state/written.txt; printf '%s\\n' 'changed fixture' > state/fixture.txt"])
               operation-timeout-ms))
      (is (= "written in first\n" (t/read-file first-start "state/written.txt" operation-timeout-ms)))
      (is (= "changed fixture\n" (t/read-file first-start "state/fixture.txt" operation-timeout-ms)))
      (print-files first-start ["state/written.txt" "state/fixture.txt"]))
    (testing "the second start has the original contents"
      (t/with-environment [second-start box {} operation-timeout-ms]
        (is (thrown? :test/no-file (t/read-file second-start "state/written.txt" operation-timeout-ms)))
        (is (= "original fixture\n" (t/read-file second-start "state/fixture.txt" operation-timeout-ms)))
        (print-files second-start ["state/written.txt" "state/fixture.txt"])
        (t/succeeded
          (t/run second-start
                 (assoc t/plain-fields :arguments
                        ["/bin/sh" "-ec" "printf '%s\\n' 'written in second' > state/second.txt"])
                 operation-timeout-ms))
        (is (= "written in second\n" (t/read-file second-start "state/second.txt" operation-timeout-ms)))
        (is (thrown? :test/no-file (t/read-file first-start "state/second.txt" operation-timeout-ms)))
        (print-files first-start ["state/second.txt"])))
    (testing "the third start receives the first start's state"
      (t/with-environment [third-start box {"received" (t/directory first-start "state")} operation-timeout-ms]
        (is (= "written in first\n" (t/read-file third-start "received/written.txt" operation-timeout-ms)))
        (is (= "changed fixture\n" (t/read-file third-start "received/fixture.txt" operation-timeout-ms)))
        (print-files third-start ["received/written.txt" "received/fixture.txt"])
        (t/succeeded
          (t/run third-start
                 (assoc t/plain-fields :arguments
                        ["/bin/sh" "-ec" "printf '%s\\n' 'changed received fixture' > received/fixture.txt"])
                 operation-timeout-ms))
        (is (= "changed received fixture\n" (t/read-file third-start "received/fixture.txt" operation-timeout-ms)))
        (is (= "changed fixture\n" (t/read-file first-start "state/fixture.txt" operation-timeout-ms)))
        (print-files first-start ["state/fixture.txt"])))))
