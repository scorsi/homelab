(ns sexp-lang.walk-test
  (:require [sexp-lang.test :refer [deftest is]]))

(deftest before [] (is true))

(deftest needs-host [host log]
  (throw (ex-info "parameterized body was called" {})))

(deftest after []
  (is false "later test ran"))
