(ns package
  (:require [package.core :refer [defpackage]]))

; TODO: requires the package `sh`, for the launcher: not declared yet, assumed present. The
; toolchains are needed by `hlab-build`, which this package requires, and not by it.
; TODO: the directory `hlab-package` exists only to keep two relocatable OCaml distributions
; apart: each carries `ld-linux-x86-64.so.2`, `libc.so.6` and `libm.so.6`. With this one at the
; root as that of `hlab-build` is, two packages would provide these three paths, which is refused
; even when the bytes are equal. The directory goes away once the C runtime is a package that both
; require and the OCaml build no longer delivers these files (ADR backlog).
(defpackage ^{:export :public} hlab-package
  {:build    [{:target "hlab-package" :outputs :all :directory "hlab-package"}]
   :commands ["hlab-package"]
   :requires ["build-cli:hlab-build"]})
