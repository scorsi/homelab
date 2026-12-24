(ns build.ordered-steps
  (:require [sexp-lang.test :refer [deftest]]
            [test.scenario :as t :refer [step]]))

(deftest ordered-steps [log]
  (step log "zeta"
    (t/log log "inside zeta"))
  (step log "alpha"
    (t/log log "inside alpha")))
