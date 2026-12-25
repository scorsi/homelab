(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^:test kernel-test
  (fn* []
    (throw (ex-info "kernel-only body was called" {}))))
