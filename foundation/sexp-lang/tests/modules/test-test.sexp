(ns sexp-lang.test-test
  (:require [sexp-lang.test :refer [deftest is testing]]))

(deftest is-success-test []
  (is (= :value (is :value)))
  (is (= [] (is [] "an empty vector is truthy")))
  (is (vector? (is [])))
  (is (= 0 (is 0)))
  (is (nan? (is ((constantly ##NaN)))))
  (is (= true (is (= 1 (+ 0 1))))))

(deftest is-failure-test []
  (let [failure (try
                  (is (get {:b 2 :a 1} :missing))
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "assertion failed: (get {:a 1 :b 2} :missing)" (ex-message failure)))
    (is (= '{:form (get {:a 1 :b 2} :missing)} (ex-data failure))))
  (let [failure (try
                  (is false "a custom message")
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "assertion failed: false — a custom message" (ex-message failure)))
    (is (= {:form false} (ex-data failure)))))

(deftest is-equality-failure-test []
  (let [failure (try
                  (is (= "alpha" (get {:value false} :value)))
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "assertion failed: (= \"alpha\" (get {:value false} :value)) (expected: \"alpha\", actual: false)"
           (ex-message failure)))
    (is (= '{:form (= "alpha" (get {:value false} :value)) :expected "alpha" :actual false}
           (ex-data failure))))
  (let [failure (try
                  (is (= 1 (+ 1 1)) "sum check")
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "assertion failed: (= 1 (+ 1 1)) — sum check (expected: 1, actual: 2)"
           (ex-message failure)))
    (is (= '{:form (= 1 (+ 1 1)) :expected 1 :actual 2} (ex-data failure))))
  (let [failure (try
                  (is (= 1 2 3))
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "assertion failed: (= 1 2 3)" (ex-message failure)))
    (is (= '{:form (= 1 2 3)} (ex-data failure)))))

(deftest thrown?-success-test []
  (let [raised (is (thrown? :user
                    :first
                    (throw (ex-info "specific error" {:step 2}))
                    (throw (error :example/unreached "unreached" {}))))]
    (is (= :user (ex-category raised)))
    (is (= "specific error" (ex-message raised)))
    (is (= {:step 2} (ex-data raised))))
  (let [raised (is (thrown? :default (first "not a sequence")) "the default catches any category")]
    (is (= :type (ex-category raised)))))

(deftest thrown?-nothing-raised-test []
  (let [failure (try
                  (is (thrown? :user :returned))
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "assertion failed: (thrown? :user :returned) (nothing was raised)"
           (ex-message failure)))
    (is (= '{:form (thrown? :user :returned)} (ex-data failure))))
  (let [failure (try
                  (is (thrown? :default (ex-info "unraised error" {})) "an error must be raised")
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "assertion failed: (thrown? :default (ex-info \"unraised error\" {})) — an error must be raised (nothing was raised)"
           (ex-message failure)))
    (is (= '{:form (thrown? :default (ex-info "unraised error" {}))} (ex-data failure)))))

(deftest thrown?-other-category-test []
  (let [original (try
                   (throw (error :example/unexpected "original error" {:source :body}))
                   (catch :example/unexpected caught caught))
        propagated (try
                     (is (thrown? :user (throw original)))
                     (catch :example/unexpected caught caught))]
    (is (= :example/unexpected (ex-category propagated)))
    (is (= "original error" (ex-message propagated)))
    (is (= {:source :body} (ex-data propagated)))
    (is (identical? original propagated))))

(deftest thrown?-malformed-test []
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.test/is (thrown?)))))
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.test/is (thrown? "user" :body))))))

(deftest testing-cause-test []
  (let [original (try
                   (is nil)
                   (catch :test/failure caught caught))
        failure (try
                  (testing "one scope" (throw original))
                  (catch :test/failure caught caught))]
    (is (= :test/failure (ex-category failure)))
    (is (= "one scope: assertion failed: nil" (ex-message failure)))
    (is (= {:form nil} (ex-data failure)))
    (is (= false (identical? original failure)))
    (is (identical? original (ex-cause failure)))))

(deftest testing-nested-causes-test []
  (let [failure (try
                  (testing "outer"
                    (testing "inner"
                      (is (= 1 2) "different values")))
                  (catch :test/failure caught caught))
        original (ex-cause failure)]
    (is (= :test/failure (ex-category failure)))
    (is (= :test/failure (ex-category original)))
    (is (= "outer: inner: assertion failed: (= 1 2) — different values (expected: 1, actual: 2)"
           (ex-message failure)))
    (is (= "assertion failed: (= 1 2) — different values (expected: 1, actual: 2)"
           (ex-message original)))
    (is (= '{:form (= 1 2) :expected 1 :actual 2} (ex-data failure)))
    (is (= '{:form (= 1 2) :expected 1 :actual 2} (ex-data original)))))

(deftest testing-other-category-test []
  (let [original (try
                   (throw (ex-info "ordinary error" {:source :body}))
                   (catch :user caught caught))
        propagated (try
                     (testing "outer"
                       (testing "inner" (throw original)))
                     (catch :user caught caught))]
    (is (= :user (ex-category propagated)))
    (is (= "ordinary error" (ex-message propagated)))
    (is (identical? original propagated))))

(deftest pure-test []
  :first
  :last)

(deftest empty-body-test [])

; Evaluate the expanded metadata and initializer locally, leaving no parameterized definition for the host.
(defmacro deftest-metadata [form]
  (meta (second (macroexpand form))))

(defmacro deftest-function [form]
  (nth (macroexpand form) 2))

(deftest deftest-shape-test []
  (is (= :last (pure-test)))
  (is (= nil (empty-body-test)))
  (let* [host :unbound-host
         _ :unbound-underscore
         named-test :unnamed
         test-function (deftest-function (deftest named-test [host _]
                                           [host _ named-test]))
         received (test-function :first :second)]
    (is (= :first (nth received 0)))
    (is (= :second (nth received 1)))
    (is (identical? test-function (nth received 2)))
    (is (thrown? :arity (test-function :first)))
    (is (thrown? :arity (test-function :first :second :extra)))))

(deftest deftest-metadata-test []
  (let [pure-meta (deftest-metadata (deftest pure []))
        single-meta (deftest-metadata (deftest single [_]))
        multiple-meta (deftest-metadata
                        (deftest ^{:doc "Needs a host and a log."
                                   :test false
                                   :arglists (quote ([incorrect]))}
                          multiple [host log]))]
    (is (= true (get pure-meta :test)))
    (is (= '([]) (get pure-meta :arglists)))
    (is (list? (get pure-meta :arglists)))
    (is (vector? (first (get pure-meta :arglists))))
    (is (= true (get single-meta :test)))
    (is (= '([_]) (get single-meta :arglists)))
    (is (list? (get single-meta :arglists)))
    (is (vector? (first (get single-meta :arglists))))
    (is (= true (get multiple-meta :test)))
    (is (= '([host log]) (get multiple-meta :arglists)))
    (is (list? (get multiple-meta :arglists)))
    (is (vector? (first (get multiple-meta :arglists))))
    (is (= "Needs a host and a log." (get multiple-meta :doc)))))

(deftest deftest-parameter-metadata-test []
  (let [definition (deftest-metadata (deftest example ^:vec [^:x host]))
        arglists (get definition :arglists)
        parameters (first arglists)]
    (is (= '([host]) arglists))
    (is (list? arglists))
    (is (vector? parameters))
    (is (= {:vec true} (meta parameters)))
    (is (= {:x true} (meta (first parameters))))))

(defn check-deftest-refusal [form message data]
  (let [failure (is (thrown? :syntax (macroexpand-1 form)))]
    (is (= :syntax (ex-category failure)) (pr-str form))
    (is (= message (ex-message failure)) (pr-str form))
    (is (= data (ex-data failure)) (pr-str form))
    (is (= (pr-str data) (pr-str (ex-data failure))) (pr-str form))
    failure))

(deftest deftest-name-refusals-test []
  (check-deftest-refusal
    '(sexp-lang.test/deftest "not-a-symbol" [])
    "deftest: the name must be a symbol without namespace"
    '{:form "not-a-symbol"})
  (check-deftest-refusal
    '(sexp-lang.test/deftest other/name [])
    "deftest: the name must be a symbol without namespace"
    '{:form other/name}))

(deftest deftest-vector-refusals-test []
  (check-deftest-refusal
    '(sexp-lang.test/deftest example)
    "deftest: expected a vector of parameters after the name, [] for none"
    '{:form nil})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example (is true))
    "deftest: expected a vector of parameters after the name, [] for none"
    '{:form (is true)})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example "not a docstring" [])
    "deftest: expected a vector of parameters after the name, [] for none"
    '{:form "not a docstring"})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example {:doc "not an attribute map"} [])
    "deftest: expected a vector of parameters after the name, [] for none"
    '{:form {:doc "not an attribute map"}}))

(deftest deftest-parameter-refusals-test []
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [[item]])
    "deftest: a parameter must be a symbol without namespace"
    '{:form [item]})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [other/item])
    "deftest: a parameter must be a symbol without namespace"
    '{:form other/item})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [& rest])
    "deftest: & cannot be a parameter"
    '{:form &})
  (let [failure (check-deftest-refusal
                  '(sexp-lang.test/deftest example [^:first item ^:second item])
                  "deftest: duplicate parameter item"
                  '{:form item})]
    (is (= {:second true} (meta (get (ex-data failure) :form)))))
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [_ _])
    "deftest: duplicate parameter _"
    '{:form _}))

(deftest deftest-trailing-ampersand-test []
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [a &])
    "deftest: & cannot be a parameter"
    '{:form &}))

(deftest deftest-nonadjacent-duplicate-test []
  (let [failure (check-deftest-refusal
                  '(sexp-lang.test/deftest example [a b ^:second a &])
                  "deftest: duplicate parameter a"
                  '{:form a})]
    (is (= {:second true} (meta (get (ex-data failure) :form))))))

(deftest deftest-refusal-order-test []
  (check-deftest-refusal
    '(sexp-lang.test/deftest other/name (&))
    "deftest: the name must be a symbol without namespace"
    '{:form other/name})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example (&))
    "deftest: expected a vector of parameters after the name, [] for none"
    '{:form (&)})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [other/item & item item])
    "deftest: a parameter must be a symbol without namespace"
    '{:form other/item})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [& other/item item item])
    "deftest: & cannot be a parameter"
    '{:form &})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [item item & other/item])
    "deftest: duplicate parameter item"
    '{:form item})
  (check-deftest-refusal
    '(sexp-lang.test/deftest example [first first second second])
    "deftest: duplicate parameter first"
    '{:form first}))

(deftest deftest-missing-name-test []
  (is (thrown? :arity (macroexpand-1 '(sexp-lang.test/deftest)))))

(deftest deftest-refusal-trace-test []
  (let [failure (is (thrown? :syntax
                      (macroexpand-1
                        '(sexp-lang.test/deftest "not-a-symbol" []))))
        expansion (first (filter (fn [frame]
                                   (and (= :expansion (get frame :kind))
                                        (= "deftest" (get frame :label))))
                           (ex-trace failure)))
        site (get expansion :site)]
    (is (= "modules/test.sexp" (get (ex-location failure) :source)))
    (is (= "tests/modules/test-test.sexp" (get site :source)))
    (is (= 26 (get site :column)))))
