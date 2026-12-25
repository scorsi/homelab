(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test false} ignored 42)
(def ^:test genuine (fn* [] :passed))
