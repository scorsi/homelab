(ns fixture)
; (def hidden-comment 0)
(def value "(def hidden-string 0)")
(defn ^:private hidden-short [] 0)
(defmacro ^{:private true} hidden-map [] nil)
(defn ^{:private false} public-false [] nil)
(def ^{:other {:private true}} public-nested 0)
(defn- hidden-alias [] nil)
(comment (def hidden-nested 0))
#_ (def hidden-discard 0)
["(def hidden-string-again 0)" (def hidden-vector 0)]
["é🙂"]	(defmacro	public-macro [] nil)
(defn
  multi-line [] nil)
