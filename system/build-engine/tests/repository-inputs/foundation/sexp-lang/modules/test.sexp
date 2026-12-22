(ns sexp-lang.test
  "Tests in the language. A test is a definition with :test true in its metadata, whose value is a
  function of no argument: it passes when the call returns and fails when it raises."
  {:export :public})

(defn failure
  "The :test/failure error of the assertion form, for the expansions of is."
  [form message detail data]
  (error :test/failure
         (str "assertion failed: " (pr-str form)
              (if (nil? message) "" (str " — " message))
              (if (nil? detail) "" (str " (" detail ")")))
         (assoc data :form form)))

(defn described-failure
  "The :test/failure error e with description before its message, for the expansions of testing."
  [description e]
  ; The cause is the failure as the assertion raised it: it alone has the place of the assertion.
  (error :test/failure
         (str description ": " (ex-message e))
         (ex-data e)
         (or (ex-cause e) e)))

; The form that raises the error of a form. A list built by the kernel has no location of its own,
; so that the error is located at the call of the macro, in the test.
(defn- raise [error-form]
  (list 'throw error-form))

; The head may be any form, and only a symbol can be looked up whatever it holds.
(defn- call-of? [form symbols]
  (and (list? form) (symbol? (first form)) (contains? symbols (first form))))

(defn- is-equal [form message]
  (let [[equal expected actual] form
        expected-value (gensym "expected")
        actual-value (gensym "actual")]
    `(let* [~expected-value ~expected
            ~actual-value ~actual
            result# (~equal ~expected-value ~actual-value)]
       (if result#
         result#
         ~(raise `(failure '~form
                           ~message
                           (str "expected: " (pr-str ~expected-value)
                                ", actual: " (pr-str ~actual-value))
                           {:expected ~expected-value :actual ~actual-value}))))))

(defn- is-thrown [form message]
  (let [[_ category & body] form]
    (when-not (keyword? category)
      (throw (error :syntax "is: expected (thrown? :category body...)" {:form form})))
    `(let* [raised# (try
                      (do ~@body)
                      nil
                      (catch ~category e# e#))]
       (if (nil? raised#)
         ~(raise `(failure '~form ~message "nothing was raised" {}))
         raised#))))

(defn- assertion [form message]
  (cond
    (call-of? form #{'thrown?}) (is-thrown form message)
    (and (call-of? form #{'= `=}) (= 3 (count form))) (is-equal form message)
    :else
    `(let* [value# ~form]
       (if value#
         value#
         ~(raise `(failure '~form ~message nil {}))))))

(defmacro is
  "The value of form when it is true, else a :test/failure error. (is (= expected actual)) reports
  both values; (is (thrown? :category body...)) is the error of that category that body raises."
  ([form] (assertion form nil))
  ([form message] (assertion form message)))

(defmacro testing
  "The value of body; a :test/failure raised inside is raised again with description before its
  message."
  [description & body]
  (let [text (gensym "description")
        e (gensym "e")]
    `(let* [~text ~description]
       (try
         (do ~@body)
         (catch :test/failure ~e ~(raise `(described-failure ~text ~e)))))))

(defmacro deftest
  "Defines name as a test: a function of no argument that evaluates body."
  [name & body]
  (when-not (and (symbol? name) (nil? (namespace name)))
    (throw (error :syntax "deftest: the name must be a symbol without namespace" {:form name})))
  `(def ~(vary-meta name (fn [m] (assoc m :test true)))
     (fn* ~name [] ~@body)))
