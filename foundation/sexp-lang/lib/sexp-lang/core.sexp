(ns sexp-lang.core {:sexp-lang/core false})

; 1. Bootstrap functions: the special forms and the kernel alone.

(def ^{:doc "true when x is false or nil, else false." :arglists '([x])}
  not
  (fn* not [x] (if x false true)))

(def ^{:doc "Whether x is nil." :arglists '([x])}
  nil?
  (fn* nil? [x] (= x nil)))

(def ^{:doc "Whether x is not nil." :arglists '([x])}
  some?
  (fn* some? [x] (not (= x nil))))

(def ^{:doc "The second item of coll, or nil." :arglists '([coll])}
  second
  (fn* second [coll] (first (rest coll))))

(def ^{:doc "The items of coll after the first as a list, or nil when there is none."
       :arglists '([coll])}
  next
  (fn* next [coll] (seq (rest coll))))

(def ^{:doc "The first item of the first item of coll." :arglists '([coll])}
  ffirst
  (fn* ffirst [coll] (first (first coll))))

(def ^{:doc "The list of the items of coll in reverse order." :arglists '([coll])}
  reverse
  (fn* reverse [coll] (reduce conj () coll)))

(def ^{:doc "The list of the items of every coll, one coll after the other."
       :arglists '([& colls])}
  concat
  (fn* concat [& colls]
    (reverse (reduce (fn* [acc coll] (reduce conj acc coll)) () colls))))

(def ^{:doc "Whether x is true or false." :arglists '([x])}
  boolean?
  (fn* boolean? [x] (= (type x) :boolean)))

(def ^{:doc "Whether x is an integer." :arglists '([x])}
  integer?
  (fn* integer? [x] (= (type x) :integer)))

(def ^{:doc "Whether x is an exact number that is not an integer." :arglists '([x])}
  ratio?
  (fn* ratio? [x] (= (type x) :ratio)))

(def ^{:doc "Whether x is a double." :arglists '([x])}
  double?
  (fn* double? [x] (= (type x) :double)))

(def ^{:doc "Whether x is a number." :arglists '([x])}
  number?
  (fn* number? [x] (contains? #{:integer :ratio :double} (type x))))

(def ^{:doc "Whether x is a string." :arglists '([x])}
  string?
  (fn* string? [x] (= (type x) :string)))

(def ^{:doc "Whether x is a keyword." :arglists '([x])}
  keyword?
  (fn* keyword? [x] (= (type x) :keyword)))

(def ^{:doc "Whether x is a symbol." :arglists '([x])}
  symbol?
  (fn* symbol? [x] (= (type x) :symbol)))

(def ^{:doc "Whether x is a list." :arglists '([x])}
  list?
  (fn* list? [x] (= (type x) :list)))

(def ^{:doc "Whether x is a vector." :arglists '([x])}
  vector?
  (fn* vector? [x] (= (type x) :vector)))

(def ^{:doc "Whether x is a map." :arglists '([x])}
  map?
  (fn* map? [x] (= (type x) :map)))

(def ^{:doc "Whether x is a set." :arglists '([x])}
  set?
  (fn* set? [x] (= (type x) :set)))

(def ^{:doc "Whether x is a function." :arglists '([x])}
  fn?
  (fn* fn? [x] (= (type x) :function)))

(def ^{:doc "Whether x is an error value." :arglists '([x])}
  error?
  (fn* error? [x] (= (type x) :error)))

(def ^{:doc "Whether x is a list, a vector, a map or a set." :arglists '([x])}
  coll?
  (fn* coll? [x] (contains? #{:list :vector :map :set} (type x))))

(def ^{:doc "Whether x is a list or a vector." :arglists '([x])}
  sequential?
  (fn* sequential? [x] (contains? #{:list :vector} (type x))))

(def ^{:doc "The last item of coll, or nil." :arglists '([coll])}
  last
  (fn* last [coll]
    (if (vector? coll)
      (peek coll)
      (reduce (fn* [_ x] x) nil coll))))

(def ^{:doc "The list of the items of coll but the last, or nil when there is none."
       :arglists '([coll])}
  butlast
  (fn* butlast [coll]
    (if (seq coll)
      (seq (pop (vec coll)))
      nil)))

; The errors of a value of the wrong kind and of a malformed form, for the caller to throw: raising
; them here, in tail position, would drop the caller from the trace.
(def ^:private type-error
  (fn* type-error [function what x]
    (error :type
           (str function ": expected " what ", got " (subs (pr-str (type x)) 1))
           nil)))

(def ^:private syntax-error
  (fn* syntax-error [macro message form]
    (error :syntax (str macro ": " message) {:form form})))

; The expansions of patterns call the next three functions: they are public for that.
(def ^{:doc "The items that a sequential pattern takes from x: x itself, or () for nil."
       :arglists '([x])}
  destructure-sequence
  (fn* destructure-sequence [x]
    (if (sequential? x)
      x
      (if (nil? x)
        ()
        (throw (type-error "destructuring" "a list, a vector or nil" x))))))

(def ^{:doc "The map or nil that a map pattern takes from x: x itself." :arglists '([x])}
  destructure-map
  (fn* destructure-map [x]
    (if (map? x)
      x
      (if (nil? x)
        nil
        (throw (type-error "destructuring" "a map or nil" x))))))

(def ^{:doc "The map of the keyword arguments xs, a list of alternating keys and values, or nil."
       :arglists '([xs])}
  destructure-arguments
  (fn* destructure-arguments [xs]
    (if (nil? xs)
      nil
      (if (not (list? xs))
        (throw (type-error "destructuring" "a list or nil" xs))
        (if (= 0 (rem (count xs) 2))
          (apply hash-map xs)
          (throw (error :type
                        (str "destructuring: expected a value for each keyword argument, got "
                             (count xs) " items")
                        nil)))))))

; A generated symbol has a namespace, and is the only symbol with a # inside its name.
(def ^:private binding-symbol?
  (fn* binding-symbol? [x]
    (if (symbol? x)
      (if (namespace x)
        (some? (index-of (name x) "#"))
        (not (= x '&)))
      false)))

; What to bind for the name x: _ is an ignored position that may be repeated, so it is bound under a
; new name each time.
(def ^:private bound-name
  (fn* bound-name [x] (if (= x '_) (gensym "_") x)))

; bind-pattern adds to acc, a vector, the let* bindings of a pattern to the value of init. The
; functions for each kind of pattern receive it as bind.
(def ^:private bind-sequence
  (fn* bind-sequence [bind macro acc pattern init]
    (let* [value (gensym "value")
           items (gensym "items")]
      ; index is that of the next item, or nil after & and its pattern.
      (loop* [acc (conj acc value init items `(destructure-sequence ~value))
              index 0
              forms (seq pattern)]
        (if (nil? forms)
          acc
          (let* [form (first forms)
                 more (next forms)]
            (if (= form :as)
              (if (if (binding-symbol? (first more)) (nil? (next more)) false)
                (conj acc (bound-name (first more)) value)
                (throw (syntax-error macro ":as must be followed by one symbol, the last" pattern)))
              (if (nil? index)
                (throw (syntax-error macro
                                     "& must be followed by one pattern, then only :as"
                                     pattern))
                (if (= form '&)
                  (if (nil? more)
                    (throw (syntax-error macro "& must be followed by a pattern" pattern))
                    (let* [others (loop* [others items n index]
                                    (if (= n 0)
                                      `(seq ~others)
                                      (recur `(rest ~others) (- n 1))))
                           others (if (map? (first more))
                                    `(destructure-arguments ~others)
                                    others)]
                      (recur (bind macro acc (first more) others) nil (next more))))
                  (recur (bind macro acc form `(nth ~items ~index nil)) (+ index 1) more))))))))))

; The form that looks key up in the map source, with the default of local when it has one.
(def ^:private lookup-form
  (fn* lookup-form [source key local defaults]
    (if (if (symbol? local) (contains? defaults local) false)
      `(get ~source ~key ~(get defaults local))
      `(get ~source ~key))))

; The key that an item of :keys, :syms or :strs looks up, or nil when the item is malformed.
(def ^:private option-key
  (fn* option-key [option item]
    (let* [kind (name option)
           space (namespace option)]
      (if (if (symbol? item) true (if (keyword? item) (= kind "keys") false))
        (if (if (namespace item) (if space true (= kind "strs")) false)
          nil
          (let* [space (if space space (namespace item))]
            (if (= kind "keys")
              (keyword space (name item))
              (if (= kind "syms")
                `(quote ~(symbol space (name item)))
                (name item)))))
        nil))))

(def ^:private bind-names
  (fn* bind-names [macro acc source defaults option items]
    (if (vector? items)
      (reduce
        (fn* [acc item]
          (let* [local-and-key
                 (try
                   (let* [key (option-key option item)]
                     (if (nil? key)
                       nil
                       [(if (if (symbol? item) (nil? (namespace item)) false)
                          item
                          (symbol nil (name item)))
                        key]))
                   ; The kernel refuses a name that is not that of a symbol or a keyword.
                   (catch :type _ nil))]
            (if (if (nil? local-and-key) false (binding-symbol? (first local-and-key)))
              (let* [local (first local-and-key)]
                (conj acc
                      (bound-name local)
                      (lookup-form source (second local-and-key) local defaults)))
              (throw (syntax-error macro
                                   (str (pr-str item) " cannot be an item of " option)
                                   items)))))
        acc
        items)
      (throw (syntax-error macro (str option " needs a vector of names") items)))))

(def ^:private check-defaults
  (fn* check-defaults [macro defaults]
    (if (map? defaults)
      (reduce (fn* [_ local]
                (if (binding-symbol? local)
                  defaults
                  (throw (syntax-error macro ":or needs a map from symbols to defaults" defaults))))
              defaults
              (keys defaults))
      (throw (syntax-error macro ":or needs a map from symbols to defaults" defaults)))))

; The map of the defaults of a map pattern, or nil without :or.
(def ^:private defaults-of
  (fn* defaults-of [macro pattern]
    (if (contains? pattern :or)
      (check-defaults macro (get pattern :or))
      nil)))

(def ^:private bind-map
  (fn* bind-map [bind macro acc pattern init]
    (let* [source (gensym "map")
           defaults (defaults-of macro pattern)]
      (reduce
        (fn* [acc entry]
          (let* [target (nth entry 0)
                 argument (nth entry 1)]
            (if (keyword? target)
              (if (= target :or)
                acc
                (if (= target :as)
                  (if (binding-symbol? argument)
                    (conj acc (bound-name argument) source)
                    (throw (syntax-error macro ":as needs a symbol" pattern)))
                  (if (if (contains? #{"keys" "syms"} (name target)) true (= target :strs))
                    (bind-names macro acc source defaults target argument)
                    (throw (syntax-error macro (str "unknown option " target " in a map pattern")
                                         pattern)))))
              (bind macro acc target (lookup-form source argument target defaults)))))
        (conj acc source `(destructure-map ~init))
        pattern))))

(def ^:private bind-pattern
  (fn* bind-pattern [macro acc pattern init]
    (if (binding-symbol? pattern)
      (conj acc (bound-name pattern) init)
      (if (vector? pattern)
        (bind-sequence bind-pattern macro acc pattern init)
        (if (map? pattern)
          (bind-map bind-pattern macro acc pattern init)
          (throw (syntax-error macro
                               (str "expected a symbol without namespace, a vector or a map to "
                                    "bind, got " (pr-str pattern))
                               pattern)))))))

(def ^{:doc "The let* bindings of bindings, a vector of patterns and forms; macro names the errors."
       :arglists '([bindings] [bindings macro])}
  destructure
  (fn* destructure
    ([bindings] (destructure bindings "destructure"))
    ([bindings macro]
     (if (if (vector? bindings) (= 0 (rem (count bindings) 2)) false)
       (loop* [acc [] forms (seq bindings)]
         (if forms
           (recur (bind-pattern macro acc (first forms) (second forms)) (next (next forms)))
           ; Plain bindings stay the vector that was written, with its location.
           (if (= acc bindings) bindings acc)))
       (throw (syntax-error macro
                            "bindings must be a vector of an even number of forms"
                            bindings))))))

; 2. Definition and binding macros.

; An arity ([param...] body...) with plain parameters only.
(def ^:private fn-arity
  (fn* fn-arity [macro arity]
    (if (vector? (first arity))
      (loop* [forms (seq (first arity)) params [] bindings []]
        (if forms
          (let* [form (first forms)]
            (if (= form '&)
              (if (= 2 (count forms))
                (let* [pattern (second forms)]
                  (if (binding-symbol? pattern)
                    (recur nil (conj params '& (bound-name pattern)) bindings)
                    (let* [param (gensym "rest")
                           init (if (map? pattern) `(destructure-arguments ~param) param)]
                      (recur nil (conj params '& param) (conj bindings pattern init)))))
                (throw (syntax-error macro "& must be followed by exactly one parameter, the last"
                                     (first arity))))
              (if (binding-symbol? form)
                (recur (next forms) (conj params (bound-name form)) bindings)
                (let* [param (gensym "param")]
                  (recur (next forms) (conj params param) (conj bindings form param))))))
          (if (= bindings [])
            (if (= params (first arity)) arity (cons params (next arity)))
            `(~params (let* ~(destructure bindings macro) ~@(next arity))))))
      (throw (syntax-error macro "expected a vector of parameters" arity)))))

; The arities as they are written in decl, [param...] body... or ([param...] body...)...
(def ^:private written-arities
  (fn* written-arities [macro decl]
    (if (vector? (first decl))
      [decl]
      (if (if (nil? decl) false (reduce (fn* [all x] (if (list? x) all false)) true decl))
        decl
        (throw (syntax-error macro
                             "expected [param...] body... or ([param...] body...)..."
                             decl))))))

(def ^:private fn-arities
  (fn* fn-arities [macro arities]
    (reduce (fn* [acc arity] (conj acc (fn-arity macro arity))) [] arities)))

(def ^{:macro true
       :doc "A function with one or several arities, destructuring its parameters."
       :arglists '([name? [params*] & body] [name? & arities])}
  fn
  (fn* fn [& decl]
    (let* [self (first decl)]
      (if (symbol? self)
        (if (binding-symbol? self)
          `(fn* ~self ~@(fn-arities "fn" (written-arities "fn" (next decl))))
          (throw (syntax-error "fn" "the name must be a symbol without namespace" self)))
        `(fn* ~@(fn-arities "fn" (written-arities "fn" decl)))))))

(def ^{:macro true
       :doc "The value of body with the patterns of bindings bound, in order, to their values."
       :arglists '([bindings & body])}
  let
  (fn* let [bindings & body]
    `(let* ~(destructure bindings "let") ~@body)))

(def ^{:macro true
       :doc "As let, and a target for recur, which gives a new value to each pattern."
       :arglists '([bindings & body])}
  loop
  (fn* loop [bindings & body]
    (let* [plain (destructure bindings "loop")]
      (if (= plain bindings)
        `(loop* ~plain ~@body)
        ; Each init sees the names of the patterns before it, so that the patterns are bound once to
        ; compute the vector of the first values. The loop binds a target to each value, and its
        ; body binds the patterns to the targets, in the same order.
        (let* [values (gensym "values")]
          (loop* [forms (seq bindings) index 0 outer [] targets [] loop-bindings [] inner []]
            (if forms
              (let* [target (gensym "target")
                     pattern (first forms)]
                (recur (next (next forms))
                       (+ index 1)
                       (conj outer target (second forms) pattern target)
                       (conj targets target)
                       (conj loop-bindings target `(nth ~values ~index))
                       (conj inner pattern target)))
              `(let* [~values (let* ~(destructure outer "loop") ~targets)]
                 (loop* ~loop-bindings
                   (let* ~(destructure inner "loop") ~@body))))))))))

; The def of a function: decl is name docstring? attributes? then arities, and flags are added to
; the metadata of the name.
(def ^:private definition
  (fn* definition [macro flags decl]
    (let [[self & decl] decl
          doc (if (string? (first decl)) {:doc (first decl)} {})
          decl (if (string? (first decl)) (next decl) decl)
          attributes (if (map? (first decl)) (first decl) {})
          decl (if (map? (first decl)) (next decl) decl)]
      (if (binding-symbol? self)
        (let [arities (written-arities macro decl)
              fn-arities (fn-arities macro arities)
              arglists (reverse (reduce (fn [acc arity] (conj acc (first arity))) () arities))
              metadata (conj (if (meta self) (meta self) {})
                             {:arglists `(quote ~arglists)}
                             doc
                             attributes
                             flags)]
          `(def ~(with-meta self metadata) (fn* ~self ~@fn-arities)))
        (throw (syntax-error macro "the name must be a symbol without namespace" self))))))

(def ^{:macro true
       :doc "Defines name as a function, with its docstring and attributes as metadata."
       :arglists '([name docstring? attributes? [params*] & body]
                   [name docstring? attributes? & arities])}
  defn
  (fn* defn [& decl] (definition "defn" {} decl)))

(def ^{:macro true
       :doc "As defn, for a name that is private to its namespace."
       :arglists '([name docstring? attributes? [params*] & body]
                   [name docstring? attributes? & arities])}
  defn-
  (fn* defn- [& decl] (definition "defn-" {:private true} decl)))

(def ^{:macro true
       :doc "As defn, for a macro: its function receives forms and returns the form to evaluate."
       :arglists '([name docstring? attributes? [params*] & body]
                   [name docstring? attributes? & arities])}
  defmacro
  (fn* defmacro [& decl] (definition "defmacro" {:macro true} decl)))

(defmacro declare
  "Declares names that are defined later in the namespace."
  [& names]
  `(do ~@(reduce (fn [acc name]
                   (if (binding-symbol? name)
                     (conj acc `(def ~name))
                     (throw (syntax-error "declare"
                                          "a name must be a symbol without namespace"
                                          name))))
                 []
                 names)))

; 3. Control macros.

(defmacro when
  "The value of body when test is true, else nil."
  [test & body]
  `(if ~test (do ~@body)))

(defmacro when-not
  "The value of body when test is false, else nil."
  [test & body]
  `(if ~test nil (do ~@body)))

(defmacro if-not
  "The value of then when test is false, else that of else, or nil without it."
  ([test then] `(if ~test nil ~then))
  ([test then else] `(if ~test ~else ~then)))

(defmacro cond
  "The value of the expression after the first true test, or nil when there is none."
  [& clauses]
  (if (= 0 (rem (count clauses) 2))
    (loop [clauses (seq (reverse clauses)) form nil]
      (if clauses
        (let [[expr test & clauses] clauses]
          (recur clauses `(if ~test ~expr ~form)))
        form))
    (throw (syntax-error "cond" "expected an expression after each test" clauses))))

(defmacro and
  "The first value of forms that is false, evaluating no further, else the last; true for none."
  [& forms]
  (if forms
    (let [[form & forms] (reverse forms)]
      (reduce (fn [more form] `(let* [value# ~form] (if value# ~more value#))) form forms))
    true))

(defmacro or
  "The first value of forms that is true, evaluating no further, else the last; nil for none."
  [& forms]
  (let [[form & forms] (reverse forms)]
    (reduce (fn [more form] `(let* [value# ~form] (if value# value# ~more))) form forms)))

; The form that binds the pattern of bindings around then. holds makes the form of the test from
; the symbol that has the value.
(defn- conditional-binding [macro bindings holds then else]
  (if (and (vector? bindings) (= 2 (count bindings)))
    (let [[pattern init] bindings
          value (gensym "value")]
      `(let* [~value ~init]
         (if ~(holds value)
           (let* ~(destructure [pattern value] macro) ~then)
           ~else)))
    (throw (syntax-error macro "expected a vector of one pattern and one form" bindings))))

(defmacro if-let
  "The value of then with the pattern bound when the bound value is true, else that of else."
  ([bindings then] `(if-let ~bindings ~then nil))
  ([bindings then else]
   (conditional-binding "if-let" bindings (fn [value] value) then else)))

(defmacro when-let
  "The value of body with the pattern bound when the bound value is true, else nil."
  [bindings & body]
  (conditional-binding "when-let" bindings (fn [value] value) `(do ~@body) nil))

(defmacro if-some
  "The value of then with the pattern bound when the bound value is not nil, else that of else."
  ([bindings then] `(if-some ~bindings ~then nil))
  ([bindings then else]
   (conditional-binding "if-some" bindings (fn [value] `(some? ~value)) then else)))

(defmacro when-some
  "The value of body with the pattern bound when the bound value is not nil, else nil."
  [bindings & body]
  (conditional-binding "when-some" bindings (fn [value] `(some? ~value)) `(do ~@body) nil))

(defn- no-match-form [value]
  `(throw (error :no-match (str "no clause matches " (pr-str ~value)) nil)))

(defn- case-constants [clause-constant]
  (if (list? clause-constant) clause-constant [clause-constant]))

; Adds constant to the set of those seen before it. One that is not orderable cannot be there, and
; is equal to nothing.
(defn- add-constant [seen constant]
  (let [with-constant (try (conj seen constant) (catch :not-orderable _ nil))]
    (cond
      (nil? with-constant) seen
      (= (count with-constant) (count seen))
      (throw (syntax-error "case" (str "duplicate constant " (pr-str constant)) constant))
      :else with-constant)))

(defmacro case
  "The value of the expression whose constant, or one of whose list of constants, equals value."
  {:arglists '([value & clauses] [value & clauses default])}
  [value & clauses]
  (let [default? (= 1 (rem (count clauses) 2))
        subject (gensym "value")
        default (if default? (last clauses) (no-match-form subject))
        clauses (if default? (butlast clauses) clauses)]
    (loop [clauses (seq clauses) seen #{}]
      (when clauses
        (recur (next (next clauses))
               (reduce add-constant seen (case-constants (first clauses))))))
    (loop [clauses (seq (reverse clauses)) form default]
      (if clauses
        (let [[expr constant & clauses] clauses
              tests (reduce (fn [acc constant] (conj acc `(= ~subject '~constant)))
                            []
                            (case-constants constant))]
          (recur clauses `(if (or ~@tests) ~expr ~form)))
        `(let* [~subject ~value] ~form)))))

(defmacro condp
  "The value of the expression of the first clause for which (pred test value) is true."
  {:arglists '([pred value & clauses] [pred value & clauses default])}
  [pred value & clauses]
  (let [function (gensym "pred")
        subject (gensym "value")]
    ; Each clause becomes a function from the form of the clauses after it to its own form.
    (loop [clauses clauses makers ()]
      (let [[test expr & more] clauses]
        (cond
          (and clauses (next clauses) (not (= expr :>>)))
          (recur more
                 (conj makers
                       (fn [form] `(if (~function ~test ~subject) ~expr ~form))))

          (and clauses (next clauses) (nil? more))
          (throw (syntax-error "condp" "expected a function after :>>" clauses))

          (and clauses (next clauses))
          (recur (next more)
                 (conj makers
                       (fn [form]
                         `(let* [result# (~function ~test ~subject)]
                            (if result# (~(first more) result#) ~form)))))

          :else
          `(let* [~function ~pred ~subject ~value]
             ~(reduce (fn [form maker] (maker form))
                      (if clauses test (no-match-form subject))
                      makers)))))))

(defmacro comment
  "nil: the forms of body are read, but not evaluated."
  [& body]
  nil)

; 4. Threading macros.

; The call form with value as its first or last argument. A list built by the kernel has no
; location of its own, so that errors are located at the macro call.
(defn- thread-first [macro value form]
  (cond
    (not (list? form)) (list form value)
    (seq form) (with-meta (cons (first form) (cons value (rest form))) (meta form))
    :else (throw (syntax-error macro "() is not a call" form))))

(defn- thread-last [macro value form]
  (cond
    (not (list? form)) (list form value)
    (seq form) (with-meta (concat form [value]) (meta form))
    :else (throw (syntax-error macro "() is not a call" form))))

; The let* that binds name to value, then to that of each of steps but the last, which is its body:
; the last step is in tail position.
(defn- bind-steps [name value steps]
  `(let* ~(reduce (fn [acc step] (conj acc name step)) [name value] (butlast steps))
     ~(if (seq steps) (last steps) name)))

(defmacro ->
  "Threads value through forms, as the first argument of each call."
  [value & forms]
  (reduce (fn [value form] (thread-first "->" value form)) value forms))

(defmacro ->>
  "Threads value through forms, as the last argument of each call."
  [value & forms]
  (reduce (fn [value form] (thread-last "->>" value form)) value forms))

(defmacro as->
  "Threads value through forms, each evaluated with name bound to the value of the one before."
  [value name & forms]
  (if (binding-symbol? name)
    (bind-steps name value forms)
    (throw (syntax-error "as->" "the name must be a symbol without namespace" name))))

(defn- some-thread [macro thread value forms]
  (let [current (gensym "value")]
    (bind-steps current
                value
                (reduce (fn [acc form]
                          (conj acc `(if (nil? ~current) nil ~(thread macro current form))))
                        []
                        forms))))

(defmacro some->
  "As ->, but stops at the first nil and returns it."
  [value & forms]
  (some-thread "some->" thread-first value forms))

(defmacro some->>
  "As ->>, but stops at the first nil and returns it."
  [value & forms]
  (some-thread "some->>" thread-last value forms))

(defn- cond-thread [macro thread value clauses]
  (let [current (gensym "value")]
    (loop [clauses clauses steps []]
      (cond
        (nil? clauses) (bind-steps current value steps)
        (nil? (next clauses)) (throw (syntax-error macro "expected a form after each test" clauses))
        :else
        (let [[test form & clauses] clauses]
          (recur clauses
                 (conj steps `(if ~test ~(thread macro current form) ~current))))))))

(defmacro cond->
  "Threads value, as -> does, through the form of each clause whose test is true."
  {:arglists '([value & clauses])}
  [value & clauses]
  (cond-thread "cond->" thread-first value clauses))

(defmacro cond->>
  "Threads value, as ->> does, through the form of each clause whose test is true."
  {:arglists '([value & clauses])}
  [value & clauses]
  (cond-thread "cond->>" thread-last value clauses))

; 5. Predicates and numbers.

(defn true?
  "Whether x is the value true."
  [x]
  (= x true))

(defn false?
  "Whether x is the value false."
  [x]
  (= x false))

(defn boolean
  "false for nil and false, true for any other value."
  [x]
  (if x true false))

(defn not=
  "Whether some argument is not equal to the next."
  ([x] false)
  ([x y] (not (= x y)))
  ([x y & more] (not (apply = x y more))))

(defn empty?
  "Whether coll has no item."
  [coll]
  (if (or (vector? coll) (map? coll) (set? coll))
    (= 0 (count coll))
    (nil? (seq coll))))

(defn not-empty
  "coll, or nil when it has no item."
  [coll]
  (if (empty? coll) nil coll))

(defn zero?
  "Whether the number x is zero."
  [x]
  (== x 0))

(defn pos?
  "Whether the number x is greater than zero."
  [x]
  (> x 0))

(defn neg?
  "Whether the number x is less than zero."
  [x]
  (< x 0))

(defn even?
  "Whether the integer n is even."
  [n]
  (= 0 (rem n 2)))

(defn odd?
  "Whether the integer n is odd."
  [n]
  (not (= 0 (rem n 2))))

(defn inc
  "The number x plus one."
  [x]
  (+ x 1))

(defn dec
  "The number x minus one."
  [x]
  (- x 1))

(defn max
  "The greatest of the numbers; the last one of equals, and NaN when there is one."
  ([x] (+ x))
  ([x y]
   ; The relation is false when there is a NaN.
   (if (or (> x y) (nan? x)) x y))
  ([x y & more] (reduce max (max x y) more)))

(defn min
  "The least of the numbers; the last one of equals, and NaN when there is one."
  ([x] (+ x))
  ([x y]
   (if (or (< x y) (nan? x)) x y))
  ([x y & more] (reduce min (min x y) more)))

(defn abs
  "The absolute value of the number x."
  [x]
  (if (> x 0) x (- 0 x)))

; 6. Functions on functions.

(defn identity
  "x itself."
  [x]
  x)

(defn constantly
  "A function of any arguments that returns x."
  [x]
  (fn [& _] x))

(defn comp
  "The function that applies fs from the last, which takes any arguments, to the first."
  ([] identity)
  ([f] f)
  ([f & fs]
   (let [[innermost & outer] (reverse (cons f fs))]
     (fn [& args]
       (reduce (fn [value f] (f value)) (apply innermost args) outer)))))

(defn partial
  "The function that calls f with args followed by its own arguments."
  ([f] f)
  ([f & args]
   (fn [& more] (apply f (concat args more)))))

(defn complement
  "The function that returns the negation of what f returns."
  [f]
  (fn [& args] (not (apply f args))))

(defn juxt
  "The function that returns the vector of what each function returns for its arguments."
  [f & fs]
  (let [fs (cons f fs)]
    (fn [& args]
      (reduce (fn [acc f] (conj acc (apply f args))) [] fs))))

(defn fnil
  "The function that calls f with a nil among its first arguments replaced by its default."
  ([f x]
   (fn [a & more]
     (apply f (if (nil? a) x a) more)))
  ([f x y]
   (fn [a b & more]
     (apply f (if (nil? a) x a) (if (nil? b) y b) more)))
  ([f x y z]
   (fn [a b c & more]
     (apply f (if (nil? a) x a) (if (nil? b) y b) (if (nil? c) z c) more))))

(defn every-pred
  "The function that tells whether every predicate is true of every argument. It tries the
  predicates in order, each over all the arguments, up to the first false result."
  [pred & preds]
  (let [preds (cons pred preds)]
    (fn [& args]
      (loop [preds (seq preds) xs args]
        (cond
          (nil? preds) true
          (nil? xs) (recur (next preds) args)
          ((first preds) (first xs)) (recur preds (next xs))
          :else false)))))

(defn some-fn
  "The function that returns the first true value of a predicate for an argument, else the last
  false one. It tries the predicates in order, each over all the arguments."
  [pred & preds]
  (let [preds (cons pred preds)]
    (fn [& args]
      (loop [preds (seq preds) xs args result nil]
        (cond
          result result
          (nil? preds) result
          (nil? xs) (recur (next preds) args result)
          :else (recur preds (next xs) ((first preds) (first xs))))))))

; 7. Sequences.

(defn some
  "The first true value of pred for an item of coll, or nil."
  [pred coll]
  (loop [items (seq coll)]
    (when items
      (or (pred (first items))
          (recur (next items))))))

(defn every?
  "Whether pred is true of every item of coll."
  [pred coll]
  (loop [items (seq coll)]
    (cond
      (nil? items) true
      (pred (first items)) (recur (next items))
      :else false)))

(defn not-any?
  "Whether pred is true of no item of coll."
  [pred coll]
  (not (some pred coll)))

(defn not-every?
  "Whether pred is false of some item of coll."
  [pred coll]
  (not (every? pred coll)))

(defn map
  "The list of the values of f for the items of coll, or for those of each coll, side by side."
  ([f coll]
   (reverse (reduce (fn [acc x] (conj acc (f x))) () coll)))
  ([f coll & colls]
   (loop [seqs (map seq (cons coll colls)) acc ()]
     (if (every? some? seqs)
       (recur (map next seqs) (conj acc (apply f (map first seqs))))
       (reverse acc)))))

(defn mapv
  "As map, but a vector."
  ([f coll]
   (reduce (fn [acc x] (conj acc (f x))) [] coll))
  ([f coll & colls]
   (vec (apply map f coll colls))))

(defn map-indexed
  "The list of the values of f for the index of each item of coll and the item."
  [f coll]
  (loop [index 0 items (seq coll) acc ()]
    (if items
      (recur (inc index) (next items) (conj acc (f index (first items))))
      (reverse acc))))

(defn filterv
  "As filter, but a vector."
  [pred coll]
  (reduce (fn [acc x] (if (pred x) (conj acc x) acc)) [] coll))

(defn filter
  "The list of the items of coll of which pred is true."
  [pred coll]
  (reverse (reduce (fn [acc x] (if (pred x) (conj acc x) acc)) () coll)))

(defn remove
  "The list of the items of coll of which pred is false."
  [pred coll]
  (reverse (reduce (fn [acc x] (if (pred x) acc (conj acc x))) () coll)))

(defn keep
  "The list of the values of f for the items of coll that are not nil."
  [f coll]
  (filter some? (map f coll)))

(defn keep-indexed
  "The list of the values of f for the index of each item of coll and the item that are not nil."
  [f coll]
  (filter some? (map-indexed f coll)))

(defn mapcat
  "The list of the items of every collection that f returns, called as map calls it."
  [f coll & colls]
  (apply concat (apply map f coll colls)))

(defn- check-integer [function n]
  (if (integer? n)
    n
    (throw (type-error function "an integer" n))))

(defn take
  "The list of the first n items of coll, or of all when there are fewer."
  [n coll]
  (loop [n (check-integer "take" n) items (seq coll) acc ()]
    (if (and (pos? n) items)
      (recur (dec n) (next items) (conj acc (first items)))
      (reverse acc))))

(defn drop
  "The list of the items of coll after the first n."
  [n coll]
  (loop [n (check-integer "drop" n) items (seq coll)]
    (if (and (pos? n) items)
      (recur (dec n) (next items))
      (or items ()))))

(defn take-while
  "The list of the items of coll before the first of which pred is false."
  [pred coll]
  (loop [items (seq coll) acc ()]
    (if (and items (pred (first items)))
      (recur (next items) (conj acc (first items)))
      (reverse acc))))

(defn drop-while
  "The list of the items of coll from the first of which pred is false."
  [pred coll]
  (loop [items (seq coll)]
    (if (and items (pred (first items)))
      (recur (next items))
      (or items ()))))

(defn take-last
  "The list of the last n items of coll, or of all when there are fewer."
  [n coll]
  (check-integer "take-last" n)
  (let [items (seq coll)]
    (drop (- (count items) n) items)))

(defn drop-last
  "The list of the items of coll but the last n, one by default."
  ([coll] (drop-last 1 coll))
  ([n coll]
   (check-integer "drop-last" n)
   (let [items (seq coll)]
     (take (- (count items) n) items))))

(defn- check-positive [function n]
  (if (and (integer? n) (pos? n))
    n
    (throw (error :type (str function ": expected a positive integer, got " (pr-str n)) nil))))

(defn take-nth
  "The list of the first item of coll and of every nth one after it."
  [n coll]
  (check-positive "take-nth" n)
  (loop [items (seq coll) acc ()]
    (if items
      (recur (seq (drop n items)) (conj acc (first items)))
      (reverse acc))))

(defn nthrest
  "The list of the items of coll after the first n."
  [coll n]
  (drop (check-integer "nthrest" n) coll))

(defn split-at
  "The vector of the list of the first n items of coll and the list of the others."
  [n coll]
  (check-integer "split-at" n)
  [(take n coll) (drop n coll)])

(defn split-with
  "The vector of what take-while and drop-while return for pred and coll."
  [pred coll]
  [(take-while pred coll) (drop-while pred coll)])

(defn range
  "The list of the numbers from start, 0 by default, to end excluded, by step, 1 by default. A step
  too small to change a double that it is added to is an :arithmetic error."
  ([end] (range 0 end 1))
  ([start end] (range start end 1))
  ([start end step]
   (when (zero? step)
     (throw (error :type (str "range: expected a step that is not zero, got " step) nil)))
   (let [before? (if (pos? step) < >)]
     (loop [x start acc ()]
       (if (before? x end)
         (let [following (+ x step)]
           (when (== following x)
             (throw (error :arithmetic (str "range: step " step " does not advance " x) nil)))
           (recur following (conj acc x)))
         (reverse acc))))))

(defn repeat
  "The list of n times x."
  [n x]
  (loop [n (check-integer "repeat" n) acc ()]
    (if (pos? n)
      (recur (dec n) (conj acc x))
      acc)))

(defn partition
  "The list of the lists of n items of coll, step apart, n by default, without an incomplete one."
  ([n coll] (partition n n coll))
  ([n step coll]
   (check-positive "partition" n)
   (check-positive "partition" step)
   (loop [items (seq coll) acc ()]
     (let [part (take n items)]
       (if (= n (count part))
         (recur (seq (drop step items)) (conj acc part))
         (reverse acc))))))

(defn partition-all
  "As partition, with the incomplete lists at the end."
  ([n coll] (partition-all n n coll))
  ([n step coll]
   (check-positive "partition-all" n)
   (check-positive "partition-all" step)
   (loop [items (seq coll) acc ()]
     (if items
       (recur (seq (drop step items)) (conj acc (take n items)))
       (reverse acc)))))

(defn partition-by
  "The list of the lists of consecutive items of coll for which f returns equal values."
  [f coll]
  (if-let [[x & items] (seq coll)]
    (loop [items items value (f x) part (list x) acc ()]
      (if items
        (let [x (first items)
              new-value (f x)]
          (if (= value new-value)
            (recur (next items) value (conj part x) acc)
            (recur (next items) new-value (list x) (conj acc (reverse part)))))
        (reverse (conj acc (reverse part)))))
    ()))

(defn group-by
  "The map from each value of f, which must be orderable, to the vector of the items of coll that
  give it."
  [f coll]
  (reduce (fn [acc x]
            (let [k (f x)]
              (assoc acc k (conj (get acc k []) x))))
          {}
          coll))

(defn frequencies
  "The map from each different item of coll to the number of times it is there. The items must be
  orderable."
  [coll]
  (reduce (fn [acc x] (assoc acc x (inc (get acc x 0)))) {} coll))

(defn distinct
  "The list of the items of coll without those equal to an earlier one. The items must be
  orderable."
  [coll]
  (loop [items (seq coll) seen #{} acc ()]
    (if items
      (let [x (first items)]
        (if (contains? seen x)
          (recur (next items) seen acc)
          (recur (next items) (conj seen x) (conj acc x))))
      (reverse acc))))

(defn dedupe
  "The list of the items of coll without those equal to the one just before."
  [coll]
  (reverse (reduce (fn [acc x] (if (and (seq acc) (= x (first acc))) acc (conj acc x)))
                   ()
                   coll)))

(defn interleave
  "The list of the first item of each coll, then the second ones, while every coll has one."
  [& colls]
  (if colls
    (apply mapcat list colls)
    ()))

(defn interpose
  "The list of the items of coll with separator between them."
  [separator coll]
  (rest (mapcat (fn [x] (list separator x)) coll)))

(defn flatten
  "The list of the items of coll, a list or a vector, and of those nested in it, at any depth."
  [coll]
  (if (or (nil? coll) (sequential? coll))
    ; pending has what follows each nested collection being visited, innermost first.
    (loop [items (seq coll) pending () acc ()]
      (if items
        (let [x (first items)]
          (if (sequential? x)
            (recur (seq x) (conj pending (next items)) acc)
            (recur (next items) pending (conj acc x))))
        (if (seq pending)
          (recur (first pending) (rest pending) acc)
          (reverse acc))))
    (throw (type-error "flatten" "a list, a vector or nil" coll))))

(defn into
  "The collection to with the items of from added, as conj adds them."
  [to from]
  (reduce conj (conj to) from))

(defn empty
  "The empty collection of the kind of coll, with its metadata; nil for nil."
  [coll]
  (case (type coll)
    :nil nil
    :list (with-meta () (meta coll))
    :vector (with-meta [] (meta coll))
    :map (with-meta {} (meta coll))
    :set (with-meta #{} (meta coll))
    (throw (type-error "empty" "a collection" coll))))

(defn sort-by
  "The list of the items of coll in the order of their keys, canonical or that of comparator."
  ([keyfn coll] (sort-by keyfn compare coll))
  ([keyfn comparator coll]
   (->> (map (fn [x] [(keyfn x) x]) coll)
        (sort (fn [a b] (comparator (nth a 0) (nth b 0))))
        (map (fn [pair] (nth pair 1))))))

; The argument whose key comes first by before?, the last one of equals.
(defn- select-key [before? keyfn x more]
  (loop [best x best-key (keyfn x) more (seq more)]
    (if more
      (let [x (first more)
            k (keyfn x)]
        (if (before? (compare best-key k) 0)
          (recur best best-key (next more))
          (recur x k (next more))))
      best)))

(defn min-key
  "The argument with the least value of keyfn in the canonical order; the last one of equals."
  ([keyfn x] x)
  ([keyfn x & more] (select-key < keyfn x more)))

(defn max-key
  "The argument with the greatest value of keyfn in the canonical order; the last one of equals."
  ([keyfn x] x)
  ([keyfn x & more] (select-key > keyfn x more)))

(defn reductions
  "The list of the successive accumulators of reduce for the same arguments."
  ([f coll]
   (if-let [[x & items] (seq coll)]
     (reductions f x items)
     (list (f))))
  ([f init coll]
   (reverse (reduce (fn [acc x] (conj acc (f (first acc) x))) (list init) coll))))

(defn zipmap
  "The map from the items of ks to those of vs, side by side."
  [ks vs]
  (into {} (map vector ks vs)))

; 8. Maps.

(defn- check-entry [function entry]
  (if (and (vector? entry) (= 2 (count entry)))
    entry
    (throw (type-error function "a map entry" entry))))

(defn- check-map [function m]
  (if (or (nil? m) (map? m))
    m
    (throw (type-error function "a map or nil" m))))

(defn key
  "The key of a map entry [k v]."
  [entry]
  (nth (check-entry "key" entry) 0))

(defn val
  "The value of a map entry [k v]."
  [entry]
  (nth (check-entry "val" entry) 1))

(defn- check-keyed [function m]
  (if (or (nil? m) (map? m) (vector? m))
    m
    (throw (type-error function "a map, a vector or nil" m))))

(defn find
  "The entry [k v] of the key k in m, a map or a vector, or nil. Its key is k as given, not the
  equal one that m has."
  [m k]
  (when (contains? (check-keyed "find" m) k)
    [k (get m k)]))

(defn get-in
  "The value at the path ks in nested collections, or not-found, nil by default."
  ([m ks] (reduce get m ks))
  ([m ks not-found]
   (loop [m m ks (seq ks)]
     (cond
       (nil? ks) m
       (contains? m (first ks)) (recur (get m (first ks)) (next ks))
       :else not-found))))

(defn update-in
  "m with the value at the path ks replaced by that of f for it and args."
  [m ks f & args]
  ; parents has the collections above m, innermost first, each with the key followed in it.
  (loop [m m ks (seq ks) parents ()]
    (let [k (first ks)]
      (if (next ks)
        (recur (get m k) (next ks) (conj parents [m k]))
        (reduce (fn [child [parent k]] (assoc parent k child))
                (assoc m k (apply f (get m k) args))
                parents)))))

(defn assoc-in
  "m with the value at the path ks set to v, and maps made for the missing levels."
  [m ks v]
  (update-in m ks (constantly v)))

(defn update
  "m with the value of the key k replaced by that of f for it and args."
  [m k f & args]
  (assoc m k (apply f (get m k) args)))

(defn merge
  "The map of the entries of maps, the last one winning for a key; nil when all are nil."
  [& maps]
  (reduce (fn [acc m]
            (cond
              (nil? (check-map "merge" m)) acc
              (nil? acc) m
              :else (conj acc m)))
          nil
          maps))

(defn merge-with
  "As merge, with the value of f for the earlier and the later values of a key in several maps."
  [f & maps]
  (let [add (fn [acc [k v]]
              (assoc acc k (if (contains? acc k) (f (get acc k) v) v)))]
    (reduce (fn [acc m]
              (cond
                (nil? (check-map "merge-with" m)) acc
                (nil? acc) m
                :else (reduce add acc m)))
            nil
            maps)))

(defn select-keys
  "The map of the entries of m, a map or a vector, whose key is in ks. Its keys are those of ks as
  given, not the equal ones that m has."
  [m ks]
  (check-keyed "select-keys" m)
  (reduce (fn [acc k]
            (if-let [entry (find m k)]
              (conj acc entry)
              acc))
          (with-meta {} (meta m))
          ks))

(defn reduce-kv
  "As reduce, f receiving the accumulator, then the key and the value of each entry of a map, or
  the index and the item of a vector."
  [f init coll]
  (if (vector? coll)
    (nth (reduce (fn [[acc index] x] [(f acc index x) (inc index)]) [init 0] coll) 0)
    (reduce (fn [acc entry] (f acc (nth entry 0) (nth entry 1)))
            init
            (check-map "reduce-kv" coll))))

(defn update-vals
  "The map of the keys of m with the value of f for each of its values."
  [m f]
  (reduce (fn [acc [k v]] (assoc acc k (f v)))
          (with-meta {} (meta m))
          (check-map "update-vals" m)))

(defn update-keys
  "The map of the values of m under the value of f for each of its keys."
  [m f]
  (reduce (fn [acc [k v]] (assoc acc (f k) v))
          (with-meta {} (meta m))
          (check-map "update-keys" m)))

; 9. List comprehension and metadata.

; The loop of the first pattern of steps, pairs of a pattern and a collection or of a modifier and
; its form. It adds the values of body to the reversed list acc.
(defn- for-loop [[[pattern coll] & steps] acc body]
  (let [items (gensym "items")
        result (gensym "result")
        inner (fn inner [[[target form] & more :as steps]]
                (cond
                  (nil? steps) `(recur (next ~items) (conj ~result ~body))
                  (= target :let) `(let* ~(destructure form "for") ~(inner more))
                  (= target :when) `(if ~form ~(inner more) (recur (next ~items) ~result))
                  (= target :while) `(if ~form ~(inner more) ~result)
                  (keyword? target)
                  (throw (syntax-error "for" (str "unknown modifier " target) target))
                  :else `(recur (next ~items) ~(for-loop steps result body))))]
    `(loop* [~items (seq ~coll) ~result ~acc]
       (if ~items
         (let* ~(destructure [pattern `(first ~items)] "for") ~(inner steps))
         ~result))))

(defmacro for
  "The list of the values of body for each item of the collections, the last one varying fastest."
  [bindings body]
  (cond
    (not (and (vector? bindings) (seq bindings) (even? (count bindings))))
    (throw (syntax-error "for" "bindings must be a vector of an even number of forms, at least two"
                         bindings))

    (keyword? (first bindings))
    (throw (syntax-error "for" "the first binding must be a pattern and a collection" bindings))

    :else
    `(reverse ~(for-loop (partition 2 bindings) () body))))

(defn vary-meta
  "x with its metadata replaced by the value of f for it and args."
  [x f & args]
  (with-meta x (apply f (meta x) args)))
