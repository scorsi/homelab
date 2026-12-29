(ns package
  (:require [package.core :refer [defpackage]]))

; TODO: requires the package `sh`, for the launcher: not declared yet, assumed present. The
; toolchains are needed by `hlab-build`, which this package requires, and not by it.
; TODO: the directory `hlab-test` keeps the C runtime that this distribution carries apart from
; that of `hlab-build`. It goes away with the directory of `hlab-package`, for the same reason.
(defpackage ^{:export :public} hlab-test
  {:build    [{:target "hlab-test" :outputs :all :directory "hlab-test"}]
   :commands ["hlab-test"]
   :requires ["build-cli:hlab-build" "package-cli:hlab-package"]})
