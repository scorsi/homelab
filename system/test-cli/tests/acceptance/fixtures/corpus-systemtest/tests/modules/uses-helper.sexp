(ns corpus.uses-helper
  (:require [corpus.helper :as h]
            [sexp-lang.test :refer [deftest]]
            [test.scenario :as t]))

(deftest check-helper [log]
  (t/log log h/answer))
