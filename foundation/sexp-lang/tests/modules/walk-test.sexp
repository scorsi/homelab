(ns sexp-lang.walk-test
  (:require [sexp-lang.test :refer [deftest is testing]]
            [sexp-lang.walk :as walk]))

(deftest walk-test []
  (testing "inner visits immediate children, then outer receives the rebuilt value"
    (let [result (walk/walk vector (fn [form] [:outer form]) '(:a [:b] {:c 3} #{:d}))]
      (is (= '[:outer ([:a] [[:b]] [{:c 3}] [#{:d}])] result))
      (is (list? (second result))))
    (let [result (walk/walk inc identity [1 2])]
      (is (= [2 3] result))
      (is (vector? result)))
    (let [result (walk/walk inc identity #{1 2})]
      (is (= #{2 3} result))
      (is (set? result))))
  (testing "a map passes each entry to inner as a vector"
    (let [result (walk/walk (fn [entry]
                             (is (vector? entry))
                             (is (= 2 (count entry)))
                             [(first entry) (inc (second entry))])
                           identity
                           {:b 2 :a 1})]
      (is (= {:a 2 :b 3} result))
      (is (map? result))))
  (testing "leaves and empty collections have no children"
    (let [unexpected (fn [form] (throw (ex-info "unexpected child" {:form form})))]
      (is (= [nil] (walk/walk unexpected vector nil)))
      (is (= [:outer 7] (walk/walk unexpected (fn [form] [:outer form]) 7)))
      (is (= '[() [] {} #{}]
             [(walk/walk unexpected identity '())
              (walk/walk unexpected identity [])
              (walk/walk unexpected identity {})
              (walk/walk unexpected identity #{})])))))

(deftest postwalk-test []
  (testing "nested collections retain their kinds"
    (let [result (walk/postwalk (fn [form] (if (number? form) (inc form) form))
                                '([1 {:items #{2 3}}] {:nested (4 5)} #{[6 7]} nil))]
      (is (= '([2 {:items #{3 4}}] {:nested (5 6)} #{[7 8]} nil) result))
      (is (list? result))
      (is (vector? (first result)))
      (is (map? (second result)))
      (is (list? (get (second result) :nested)))
      (is (set? (get (second (first result)) :items)))
      (is (vector? (first (nth result 2))))))
  (testing "the parent sees already transformed children"
    (is (= 2 (walk/postwalk (fn [form]
                              (cond
                                (vector? form) (second form)
                                (number? form) (inc form)
                                :else form))
                            [:box 1])))
    (is (= [1] (walk/postwalk (fn [form]
                                (cond
                                  (= :seed form) [1]
                                  (number? form) (inc form)
                                  :else form))
                              :seed))))
  (is (= {:new 2}
         (walk/postwalk (fn [form]
                          (if (and (vector? form) (= :old (first form)))
                            [:new (inc (second form))]
                            form))
                        {:old 1})))
  (is (= '[() [] {} #{} nil] (walk/postwalk identity '[() [] {} #{} nil]))))

(deftest prewalk-test []
  (testing "nested collections retain their kinds"
    (let [result (walk/prewalk (fn [form] (if (number? form) (inc form) form))
                               '[{:nested (1 2)} (3 [4]) #{[5 6]} nil])]
      (is (= '[{:nested (2 3)} (4 [5]) #{[6 7]} nil] result))
      (is (vector? result))
      (is (map? (first result)))
      (is (list? (get (first result) :nested)))
      (is (list? (second result)))
      (is (vector? (second (second result))))
      (is (set? (nth result 2)))
      (is (vector? (first (nth result 2))))))
  (testing "the parent can replace its children before they are visited"
    (is (= 1 (walk/prewalk (fn [form]
                             (cond
                               (vector? form) (second form)
                               (number? form) (inc form)
                               :else form))
                           [:box 1])))
    (is (= [2] (walk/prewalk (fn [form]
                               (cond
                                 (= :seed form) [1]
                                 (number? form) (inc form)
                                 :else form))
                             :seed))))
  (is (= {:new 2}
         (walk/prewalk (fn [form]
                         (cond
                           (and (vector? form) (= :old (first form))) [:new (second form)]
                           (number? form) (inc form)
                           :else form))
                       {:old 1})))
  (is (= '[() [] {} #{} nil] (walk/prewalk identity '[() [] {} #{} nil]))))

(deftest postwalk-replace-test []
  (is (= '(:new [:new {:new #{:new}}] {:unchanged (nil false)})
         (walk/postwalk-replace {:old :new :absent nil :flag false}
                                '(:old [:old {:old #{:old}}] {:unchanged (:absent :flag)}))))
  (is (= [[1] [:done]] (walk/postwalk-replace {:seed [1] 1 :done} [:seed [1]])))
  (is (= :whole (walk/postwalk-replace {:old :new [:new] :whole} [:old])))
  (is (= :replacement (walk/postwalk-replace {nil :replacement} nil)))
  (is (= nil (walk/postwalk-replace {} nil)))
  (is (thrown? :type (walk/postwalk-replace #{1} 1)))
  (let [result (walk/postwalk-replace {} '([{} #{}]))]
    (is (list? result))
    (is (vector? (first result)))
    (is (map? (first (first result))))
    (is (set? (second (first result))))))

(deftest prewalk-replace-test []
  (is (= '[(:new {:new #{:new}}) {:unchanged [nil false]}]
         (walk/prewalk-replace {:old :new :absent nil :flag false}
                               '[(:old {:old #{:old}}) {:unchanged [:absent :flag]}])))
  (is (= [[:done] [:done]] (walk/prewalk-replace {:seed [1] 1 :done} [:seed [1]])))
  (is (= :whole (walk/prewalk-replace {[:old] :whole :old :new} [:old])))
  (is (= :replacement (walk/prewalk-replace {nil :replacement} nil)))
  (is (= nil (walk/prewalk-replace {} nil)))
  (is (thrown? :type (walk/prewalk-replace [:x] 0)))
  (let [result (walk/prewalk-replace {} '[({} #{})])]
    (is (vector? result))
    (is (list? (first result)))
    (is (map? (first (first result))))
    (is (set? (second (first result))))))

(deftest keywordize-keys-test []
  (let [result (walk/keywordize-keys
                '({"sample/entry" [{"kind" "fruit"} ({"deep" 1}) #{{"leaf" 2}}]
                   :present "string value" marker "symbol key" 7 "numeric key"}
                  ["outside" :outside]))]
    (is (= '({:sample/entry [{:kind "fruit"} ({:deep 1}) #{{:leaf 2}}]
              :present "string value" marker "symbol key" 7 "numeric key"}
             ["outside" :outside]) result))
    (is (list? result))
    (let [entries (get (first result) :sample/entry)]
      (is (vector? entries))
      (is (map? (first entries)))
      (is (list? (second entries)))
      (is (set? (nth entries 2)))))
  (is (= {} (walk/keywordize-keys {})))
  (is (= nil (walk/keywordize-keys nil)))
  (is (= #{"name" :name} (walk/keywordize-keys #{"name" :name}))))

(deftest stringify-keys-test []
  (let [result (walk/stringify-keys
                '[{:sample/entry [({:kind :fruit}) {:deep 1} #{{:leaf 2}}]
                   "present" :keyword-value marker :symbol-key 7 :numeric-key}
                  (:outside "outside")])]
    (is (= '[{"entry" [({"kind" :fruit}) {"deep" 1} #{{"leaf" 2}}]
              "present" :keyword-value marker :symbol-key 7 :numeric-key}
             (:outside "outside")] result))
    (is (vector? result))
    (let [entries (get (first result) "entry")]
      (is (vector? entries))
      (is (list? (first entries)))
      (is (map? (second entries)))
      (is (set? (nth entries 2))))
    (is (list? (second result))))
  (is (= {} (walk/stringify-keys {})))
  (is (= nil (walk/stringify-keys nil)))
  (is (= #{"name" :name} (walk/stringify-keys #{"name" :name}))))
