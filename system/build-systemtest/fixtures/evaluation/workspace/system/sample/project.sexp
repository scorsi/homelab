(ns build
  {:project "sample" :product "sample"}
  (:require [build.core :refer [deftarget]]
            [build.files :refer [files]]))

(deftarget greeting
  (files {:kind :data :role "message" :srcs ["greeting.txt"]}))

(deftarget farewell
  (files {:kind :data :role "message" :srcs ["farewell.txt"]}))
