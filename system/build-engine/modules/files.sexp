(ns build.files
  "The files rule, which exports source files as they are, with no toolchain."
  {:export :public}
  (:require [build.native :as native]))

(def ^{:doc "The unnamed target value of the files rule, which exports its sources as artifacts.
  fields is a map of these fields, all required:
  :kind, the artifact kind, :c-header for C headers or :data for plain files;
  :role, the leaf name of the directory in which a dependent mounts them;
  :srcs, a set of at least one path."
       :arglists '([fields])}
  files
  native/files)
