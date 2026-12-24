(ns sexp-lang.set-test
  (:require [sexp-lang.test :refer [deftest is]]
            [sexp-lang.set :as set]))

(deftest union-test []
  (is (= #{} (set/union)))
  (is (= #{1 2} (set/union #{1 2})))
  (is (= #{1 2 3} (set/union #{1 2} #{2 3})))
  (is (= #{1 1.0 2 :a} (set/union #{1 :a} nil #{1.0} #{2 :a})))
  (is (set? (set/union nil)))
  (is (= #{} (set/union nil nil)))
  (is (= #{1} (set/union nil #{1})))
  (is (= #{1} (set/union #{1} #{})))
  (is (= #{nil false} (set/union #{nil} #{false})))
  (is (thrown? :type (set/union [1])))
  (is (thrown? :type (set/union #{1} [])))
  (is (thrown? :type (set/union #{1} nil {:a 1}))))

(deftest intersection-test []
  (is (= #{1 2} (set/intersection #{1 2})))
  (is (= #{2} (set/intersection #{1 2} #{2 3})))
  (is (= #{3} (set/intersection #{1 2 3} #{2 3 4} #{1 3 4})))
  (is (= #{nil} (set/intersection #{nil false} #{nil true})))
  (is (= #{} (set/intersection #{1} #{1.0})))
  (is (set? (set/intersection nil)))
  (is (= #{} (set/intersection nil #{1})))
  (is (= #{} (set/intersection #{1} #{})))
  (is (= #{} (set/intersection #{1} #{1 2} nil)))
  (is (thrown? :type (set/intersection [1])))
  (is (thrown? :type (set/intersection {:a 1} #{1})))
  (is (thrown? :type (set/intersection #{} nil [1]))))

(deftest difference-test []
  (is (= #{1 2} (set/difference #{1 2})))
  (is (= #{1} (set/difference #{1 2} #{2 3})))
  (is (= #{1 4} (set/difference #{1 2 3 4} #{2 5} nil #{3})))
  (is (= #{nil} (set/difference #{nil false} #{false})))
  (is (= #{1} (set/difference #{1 1.0} #{1.0})))
  (is (set? (set/difference nil)))
  (is (= #{} (set/difference nil #{1})))
  (is (= #{1} (set/difference #{1} nil)))
  (is (= #{} (set/difference #{1} #{1})))
  (is (thrown? :type (set/difference "abc")))
  (is (thrown? :type (set/difference #{1} [1])))
  (is (thrown? :type (set/difference #{1} #{1} {:a 1}))))

(deftest subset?-test []
  (is (= true (set/subset? #{1} #{1 2})))
  (is (= true (set/subset? #{1 2} #{1 2})))
  (is (= true (set/subset? #{nil} #{nil false})))
  (is (= false (set/subset? #{1 3} #{1 2})))
  (is (= false (set/subset? #{1} #{1.0})))
  (is (= true (set/subset? nil #{1})))
  (is (= true (set/subset? #{} nil)))
  (is (= true (set/subset? nil nil)))
  (is (= false (set/subset? #{1} nil)))
  (is (thrown? :type (set/subset? [1] #{1})))
  (is (thrown? :type (set/subset? #{} [1]))))

(deftest superset?-test []
  (is (= true (set/superset? #{1 2} #{1})))
  (is (= true (set/superset? #{1 2} #{1 2})))
  (is (= true (set/superset? #{nil false} #{false})))
  (is (= false (set/superset? #{1 2} #{1 3})))
  (is (= false (set/superset? #{1.0} #{1})))
  (is (= true (set/superset? #{1} nil)))
  (is (= true (set/superset? nil #{})))
  (is (= true (set/superset? nil nil)))
  (is (= false (set/superset? nil #{1})))
  (is (thrown? :type (set/superset? [1] #{})))
  (is (thrown? :type (set/superset? #{1} [1]))))

(deftest select-test []
  (is (= #{2 4} (set/select even? #{1 2 3 4})))
  (is (= #{:truthy 0} (set/select identity #{nil false :truthy 0})))
  (is (= #{nil false} (set/select not #{nil false :truthy 0})))
  (is (= #{} (set/select even? #{1 3})))
  (is (= #{} (set/select even? #{})))
  (is (= #{} (set/select even? nil)))
  (is (set? (set/select even? #{1 2})))
  (is (thrown? :type (set/select even? [1 2])))
  (is (thrown? :type (set/select identity {:a 1}))))

(deftest rename-keys-test []
  (is (= {:new 1 :keep 2}
         (set/rename-keys {:old 1 :keep 2} {:old :new :missing :unused})))
  (is (= {"new" nil :updated false}
         (set/rename-keys {"old" nil :flag false} {"old" "new" :flag :updated})))
  (is (= {:same 1} (set/rename-keys {:same 1} {:same :same})))
  (is (= {:a 1} (set/rename-keys {:a 1} {})))
  (is (= {} (set/rename-keys {} {:a :b})))
  (is (= {} (set/rename-keys nil {:a :b})))
  (is (map? (set/rename-keys {:old 1} {:old :new})))
  (is (thrown? :type (set/rename-keys 7 {:a :b})))
  (is (thrown? :type (set/rename-keys {:a 1} 7))))

(deftest map-invert-test []
  (is (= {1 :a 2 :b} (set/map-invert {:b 2 :a 1})))
  (is (= {nil :absent false :flag "é" :text}
         (set/map-invert {:absent nil :flag false :text "é"})))
  (is (= {1 :exact 1.0 :double} (set/map-invert {:exact 1 :double 1.0})))
  (is (= {} (set/map-invert {})))
  (is (map? (set/map-invert {:a 1})))
  (is (thrown? :type (set/map-invert 7))))
