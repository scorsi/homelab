(ns package.core
  "What every package file uses: defpackage declares a package and flat places the exports of a
  build target at the root of its tree."
  {:export :public}
  (:require [package.native]))

(defmacro defpackage
  "Declares the package name. fields is a map of three fields, all required: :build, a list of
  placements; :commands, a list of command names; :requires, a list of packages. The name is
  defined as the package value and marked :package/package. ^{:export :product} on the name
  exports the package to the projects of its product, ^{:export :public} to every project that may
  depend on its layer; without it the package is private to its project."
  [name fields]
  ; No form of the expansion may carry a location of this file, so that an error of package is
  ; located at the call of defpackage: the lists are built by list and the symbols by symbol, a
  ; quoted symbol keeping the place where it is written. A name that is not a symbol is replaced
  ; by nil, which def refuses at the call.
  (list (symbol "def")
        (when (symbol? name)
          (with-meta name (assoc (meta name) :package/package true)))
        (list (symbol "package.native" "package") (str name) fields)))

(defn flat
  "The placement of every export of target at the root of the package tree. target is a string:
  the name of a target of the package file's own project, or a label PROJECT:TARGET."
  [target]
  {:target target :outputs :all :directory "."})
