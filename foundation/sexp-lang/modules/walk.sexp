(ns sexp-lang.walk
  "Functions that rebuild nested collections. An entry of a map is visited as a vector [k v]."
  {:export :public})

(defn walk
  "What outer returns for form with each of its items, when it is a collection, replaced by the
  value of inner. An entry of a map for which inner returns nil is left out."
  [inner outer form]
  (outer
    (cond
      (list? form) (with-meta (map inner form) (meta form))
      (vector? form) (with-meta (mapv inner form) (meta form))
      (map? form) (into (empty form) (keep inner form))
      (set? form) (into (empty form) (map inner form))
      :else form)))

(defn postwalk
  "The form with each form in it, then itself, replaced by the value of f, the innermost first."
  [f form]
  (walk (fn [x] (postwalk f x)) f form))

(defn prewalk
  "The form with itself, then each form in what results, replaced by the value of f."
  [f form]
  (walk (fn [x] (prewalk f x)) identity (f form)))

; The function that replaces a key of the map replacements by its value. A value that is not
; orderable is not a key of any map.
(defn- replacer [function replacements]
  (when-not (or (nil? replacements) (map? replacements))
    (throw (error :type
                  (str function ": argument 1: expected a map or nil, got "
                       (subs (pr-str (type replacements)) 1))
                  nil)))
  (fn [x]
    (if (try (contains? replacements x) (catch :not-orderable _ false))
      (get replacements x)
      x)))

(defn postwalk-replace
  "The form with each form that is a key of the map replacements replaced by its value, the
  innermost first."
  [replacements form]
  (postwalk (replacer "postwalk-replace" replacements) form))

(defn prewalk-replace
  "The form with each form that is a key of the map replacements replaced by its value, the
  outermost first: what replaces a form is visited too."
  [replacements form]
  (prewalk (replacer "prewalk-replace" replacements) form))

(defn- walk-keys [f form]
  (postwalk (fn [x] (if (map? x) (update-keys x f) x)) form))

(defn keywordize-keys
  "The form with the string keys of its maps, at any depth, replaced by keywords."
  [form]
  (walk-keys (fn [k] (if (string? k) (keyword k) k)) form))

(defn stringify-keys
  "The form with the keyword keys of its maps, at any depth, replaced by their names, as strings."
  [form]
  (walk-keys (fn [k] (if (keyword? k) (name k) k)) form))
