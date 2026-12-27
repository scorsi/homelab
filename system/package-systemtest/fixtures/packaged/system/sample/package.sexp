(ns package (:require [package.core :refer [defpackage flat]]))

(defpackage ^{:export :public} hlab-sample
  {:build [(flat "hlab-sample")] :commands ["hlab-sample"] :requires []})
