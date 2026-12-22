(ns build.core
  "What every build file uses, whatever its rules: deftarget declares a target and glob selects
  source files by a pattern."
  {:export :public}
  (:require [build.native :as native]))

(defmacro deftarget
  "Declares the target name, whose value is the target value of a rule function. The name is
  defined as that value named name, and marked :build/target. ^{:export :product} on the name
  exports the target to the projects of its product, ^{:export :public} to every project that may
  depend on its layer; without it the target is private to its project."
  [name value]
  ; No form of the expansion may carry a location of this file, so that an error of target is
  ; located at the call of deftarget: the lists are built by list and the symbols by symbol, a
  ; quoted symbol keeping the place where it is written. A name that is not a symbol is replaced
  ; by nil, which def refuses at the call.
  (list (symbol "def")
        (when (symbol? name)
          (with-meta name (assoc (meta name) :build/target true)))
        (list (symbol "build.native" "target") (str name) value)))

(def ^{:doc "The glob value of pattern, an item of a list of sources. It is resolved within the
  package after evaluation and is never a list of paths. A component may contain *, and a
  component ** matches zero or more components."
       :arglists '([pattern])}
  glob
  native/glob)
