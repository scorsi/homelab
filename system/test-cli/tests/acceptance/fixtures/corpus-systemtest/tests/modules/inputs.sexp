(ns corpus.inputs
  (:require [sexp-lang.test :refer [deftest]]
            [test.scenario :as t]))

(deftest check-artifact [box log]
  (let [e (t/start box {} 10000)]
    (t/log log (t/read-file e "sample" 10000))))

(deftest check-package [box log]
  (let [e (t/start box {} 10000)
        r (t/succeeded (t/run e (merge t/plain-fields {:arguments ["./hlab-probe"]}) 10000))]
    (t/log log (get r :stdout))))
