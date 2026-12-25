(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test true :arglists '[[a]]} x
  (fn* []
    (throw (ex-info "vector-arglists body was called" {}))))
