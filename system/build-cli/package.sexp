(ns package
  (:require [package.core :refer [defpackage flat]]))

; TODO: requires the packages `sh`, `ocaml`, `rust`, `zig`: not declared yet, assumed present.
(defpackage ^{:export :public} hlab-build
  {:build    [(flat "hlab-build")]
   :commands ["hlab-build"]
   :requires []})
