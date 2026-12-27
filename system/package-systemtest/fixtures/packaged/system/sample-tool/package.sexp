(ns package (:require [package.core :refer [defpackage]]))

(defpackage ^{:export :public} hlab-sample-tool
  {:build [{:target "hlab-sample-tool" :outputs :all :directory "hlab-sample-tool"}]
   :commands ["hlab-sample-tool"] :requires ["sample:hlab-sample"]})
