(ns sexp-lang.test-test
  (:require [sexp-lang.test :refer [deftest is testing]]))

(deftest is-success-test
  (is (= :value (is :value)))
  (is (= [] (is [] "an empty vector is truthy")))
  (is (vector? (is [])))
  (is (= 0 (is 0)))
  (is (nan? (is ((constantly ##NaN)))))
  (is (= true (is (= 1 (+ 0 1))))))

(deftest is-failure-test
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

(deftest is-equality-failure-test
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

(deftest thrown?-success-test
  (let [raised (is (thrown? :user
                    :first
                    (throw (ex-info "specific error" {:step 2}))
                    (throw (error :example/unreached "unreached" {}))))]
    (is (= :user (ex-category raised)))
    (is (= "specific error" (ex-message raised)))
    (is (= {:step 2} (ex-data raised))))
  (let [raised (is (thrown? :default (first "not a sequence")) "the default catches any category")]
    (is (= :type (ex-category raised)))))

(deftest thrown?-nothing-raised-test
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

(deftest thrown?-other-category-test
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

(deftest thrown?-malformed-test
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.test/is (thrown?)))))
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.test/is (thrown? "user" :body))))))

(deftest testing-cause-test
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

(deftest testing-nested-causes-test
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

(deftest testing-other-category-test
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
