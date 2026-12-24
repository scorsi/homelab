(ns sexp-lang.core-test (:require [sexp-lang.test :refer [deftest is testing]]))

; Bootstrap functions and predicates

(deftest not-test []
  (is (not nil))
  (is (not false))
  (is (= false (not true)))
  (is (= false (not []))))

(deftest nil?-test []
  (is (nil? nil))
  (is (= false (nil? false)))
  (is (= false (nil? '()))))

(deftest some?-test []
  (is (some? false))
  (is (some? {}))
  (is (= false (some? nil))))

(deftest second-test []
  (is (= 2 (second '(1 2 3))))
  (is (= 2 (second [1 2 3])))
  (is (= [:b 2] (second {:b 2 :a 1})))
  (is (= 2 (second #{3 1 2})))
  (is (= nil (second [1])))
  (is (= nil (second [])))
  (is (= nil (second nil)))
  (is (thrown? :type (second "abc"))))

(deftest next-test []
  (is (= '(2 3) (next '(1 2 3))))
  (is (= '(2) (next #{2 1})))
  (is (= '([:b 2]) (next {:b 2 :a 1})))
  (is (list? (next [1 2])))
  (is (= 0 (count (next [1]))))
  (is (= 0 (count (next '()))))
  (is (= 0 (count (next nil))))
  (is (thrown? :type (next 7))))

(deftest ffirst-test []
  (is (= 1 (ffirst '((1 2) (3 4)))))
  (is (= 1 (ffirst [[1 2] [3 4]])))
  (is (= :a (ffirst {:b 2 :a 1})))
  (is (= 1 (ffirst #{[3] [1 2]})))
  (is (= nil (ffirst [nil])))
  (is (= nil (ffirst [])))
  (is (= nil (ffirst nil)))
  (is (thrown? :type (ffirst [1]))))

(deftest last-test []
  (is (= 3 (last '(1 2 3))))
  (is (= 3 (last [1 2 3])))
  (is (= [:b 2] (last {:b 2 :a 1})))
  (is (= 3 (last #{3 1 2})))
  (is (= nil (last [])))
  (is (= nil (last nil))))

(deftest butlast-test []
  (is (= '(1 2) (butlast '(1 2 3))))
  (is (= '(1 2) (butlast #{3 2 1})))
  (is (= '([:a 1]) (butlast {:b 2 :a 1})))
  (is (list? (butlast [1 2 3])))
  (is (= 0 (count (butlast [1]))))
  (is (= 0 (count (butlast []))))
  (is (= 0 (count (butlast nil)))))

(deftest concat-test []
  (is (= '() (concat)))
  (is (= '() (concat nil)))
  (is (= '(1 2) (concat [1 2])))
  (is (= '(1 2 3) (concat '(1) [2 3])))
  (is (= '(1 2 3 [:a 4] [:b 5]) (concat [1] nil [] #{3 2} {:b 5 :a 4})))
  (is (list? (concat [] []))))

(deftest reverse-test []
  (is (= '(3 2 1) (reverse '(1 2 3))))
  (is (= '(3 2 1) (reverse #{2 3 1})))
  (is (= '([:b 2] [:a 1]) (reverse {:b 2 :a 1})))
  (is (list? (reverse [1 2])))
  (is (= '() (reverse [])))
  (is (= '() (reverse nil))))

(deftest boolean?-test []
  (is (boolean? true))
  (is (boolean? false))
  (is (= false (boolean? 0)))
  (is (= false (boolean? nil))))

(deftest number?-test []
  (is (number? 2))
  (is (number? 1/2))
  (is (number? 2.0))
  (is (= false (number? "2")))
  (is (= false (number? nil))))

(deftest integer?-test []
  (is (integer? 9223372036854775808))
  (is (integer? 4/2))
  (is (= false (integer? 1/2)))
  (is (= false (integer? 2.0)))
  (is (= false (integer? nil))))

(deftest ratio?-test []
  (is (ratio? -3/2))
  (is (= false (ratio? 4/2)))
  (is (= false (ratio? 1.5)))
  (is (= false (ratio? nil))))

(deftest double?-test []
  (is (double? 1.0))
  (is (double? ##Inf))
  (is (= false (double? 1)))
  (is (= false (double? 3/2)))
  (is (= false (double? nil))))

(deftest string?-test []
  (is (string? "abc"))
  (is (string? ""))
  (is (= false (string? :abc)))
  (is (= false (string? nil))))

(deftest keyword?-test []
  (is (keyword? :a))
  (is (keyword? :example/a))
  (is (= false (keyword? 'a)))
  (is (= false (keyword? nil))))

(deftest symbol?-test []
  (is (symbol? 'a))
  (is (symbol? 'example/a))
  (is (= false (symbol? "a")))
  (is (= false (symbol? nil))))

(deftest list?-test []
  (is (list? '(1 2)))
  (is (list? '()))
  (is (= false (list? [1 2])))
  (is (= false (list? nil))))

(deftest vector?-test []
  (is (vector? [1 2]))
  (is (vector? []))
  (is (= false (vector? '(1 2))))
  (is (= false (vector? nil))))

(deftest map?-test []
  (is (map? {:a 1}))
  (is (map? {}))
  (is (= false (map? [[:a 1]])))
  (is (= false (map? nil))))

(deftest set?-test []
  (is (set? #{1}))
  (is (set? #{}))
  (is (= false (set? [1])))
  (is (= false (set? nil))))

(deftest fn?-test []
  (is (fn? (fn* [x] x)))
  (is (fn? +))
  (is (= false (fn? :a)))
  (is (= false (fn? nil))))

(deftest error?-test []
  (is (error? (ex-info "example" {})))
  (is (error? (error :example/failure "example" nil)))
  (is (= false (error? {:category :user})))
  (is (= false (error? nil))))

(deftest coll?-test []
  (is (coll? '()))
  (is (coll? [1]))
  (is (coll? {:a 1}))
  (is (coll? #{}))
  (is (= false (coll? "abc")))
  (is (= false (coll? nil))))

(deftest sequential?-test []
  (is (sequential? '()))
  (is (sequential? [1]))
  (is (= false (sequential? {:a 1})))
  (is (= false (sequential? #{1})))
  (is (= false (sequential? "abc")))
  (is (= false (sequential? nil))))

; Exercise the generated bindings without going through the core let macro.
(def ^:macro bind-with-destructure
  (fn* [bindings body]
    (list 'let* (destructure bindings) body)))

(deftest destructure-test []
  (is (= '[a 1 b a] (destructure '[a 1 b a])))
  (is (vector? (destructure '[])))
  (is (= '[1 2] (bind-with-destructure [[a {:keys [b]}] [1 {:b 2}]] [a b])))
  (is (= [nil :fallback]
         (bind-with-destructure [[a] nil {:keys [b] :or {b :fallback}} nil] [a b]))))

; Binding and definition macros

(deftest fn-test []
  (testing "named, fixed and variadic arities"
    (let [f (fn sum
              ([] 0)
              ([x] x)
              ([x y & more] (apply + x y more)))]
      (is (= 0 (f)))
      (is (= 3 (f 3)))
      (is (= 7 (f 3 4)))
      (is (= 15 (f 3 4 8)))))
  (is (= 24 ((fn factorial [n] (if (zero? n) 1 (* n (factorial (dec n))))) 4)))
  (is (= '[1 (2 3) [1 2 3]] ((fn [[x & more :as all]] [x more all]) [1 2 3])))
  (is (= [nil nil] ((fn [[x y]] [x y]) nil)))
  (is (= [7 false] ((fn [& {:keys [n flag] :or {n 7 flag true}}] [n flag]) :flag false)))
  (is (thrown? :arity ((fn [x] x))))
  (is (thrown? :type ((fn [{:keys [x]}] x) [])))
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.core/fn [[x &]] x)))))

(deftest let-test []
  (testing "sequential bindings and sequential patterns"
    (is (= :body (let [] :body)))
    (is (= 5 (let [a 2 b (+ a 3)] b)))
    (let [[head & tail :as all] '(1 2 3)]
      (is (= '[1 (2 3) (1 2 3)] [head tail all]))
      (is (list? tail))
      (is (list? all)))
    (is (= [1 nil] (let [[a b] [1]] [a b])))
    (is (= [nil nil] (let [[a b] nil] [a b]))))
  (testing "associative bindings and nested patterns"
    (is (= '[1 2 3 4 5 :fallback false
             {:a 1 "b" 2 c 3 :example/d 4 :raw [5] :flag false}]
           (let [{:keys [a flag absent] :strs [b] :syms [c] :example/keys [d]
                  [nested] :raw :or {absent :fallback flag true} :as all}
                 '{:a 1 "b" 2 c 3 :example/d 4 :raw [5] :flag false}]
             [a b c d nested absent flag all])))
    (is (= [nil 9] (let [{:keys [a b] :or {a 8 b 9}} {:a nil}] [a b])))
    (is (= [nil 9 nil] (let [{:keys [a b] :or {b 9} :as all} nil] [a b all])))
    (is (= 3 (let [{a :explicit} {:explicit 3}] a))))
  (is (thrown? :type (let [[x] "abc"] x)))
  (is (thrown? :type (let [[x] {:a 1}] x)))
  (is (thrown? :type (let [{:keys [x]} "abc"] x)))
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.core/let [{:or nil} nil] 1))))
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.core/let [{:keys :a} {}] 1))))
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.core/let [[x &] []] x)))))

(deftest loop-test []
  (is (= :done (loop [] :done)))
  (is (= 10 (loop [n 4 sum 0] (if (zero? n) sum (recur (dec n) (+ sum n))))))
  (is (= 2 (loop [[x] [1] x 2] x)))
  (is (= 2 (loop [[x] [1] x 1] (if (= x 1) (recur [3] 2) x))))
  (is (= '[3 (4) [3 4]]
         (loop [[n & more :as all] [1 2] limit (+ n 2)]
           (if (= n limit) [n more all] (recur [(inc n) (+ n 2)] limit)))))
  (is (= [0 :kept]
         (loop [{:keys [n label] :or {n 2 label :kept}} nil]
           (if (zero? n) [n label] (recur {:n (dec n) :label label})))))
  (is (thrown? :syntax (macroexpand-1 '(sexp-lang.core/loop [[x &] []] x)))))

(defn sample-definition
  "Combine positional and keyword arguments."
  {:test-fixture true}
  ([] :empty)
  ([[x y]] [x y])
  ([{:keys [base]} extra & {:keys [offset] :or {offset 0}}]
   (+ base extra offset)))

(deftest defn-test []
  (is (= :empty (sample-definition)))
  (is (= [1 2] (sample-definition '(1 2))))
  (is (= [nil nil] (sample-definition nil)))
  (is (= 3 (sample-definition {:base 1} 2)))
  (is (= 7 (sample-definition {:base 1} 2 :offset 4)))
  (is (thrown? :type (sample-definition {:x 1}))))

(defn- sample-private "Read a field." [{:keys [x] :or {x :fallback}}] x)

(deftest defn--test []
  (is (= 7 (sample-private {:x 7})))
  (is (= :fallback (sample-private {})))
  (is (= :fallback (sample-private nil))))

(defmacro sample-macro
  "Return code with one evaluated argument or quote several argument forms."
  {:test-fixture true}
  ([] :empty)
  ([[x]] `(let [result# ~x] (inc result#)))
  ([x y & more] (list 'quote (cons x (cons y more)))))

(deftest defmacro-test []
  (is (= :empty (sample-macro)))
  (is (= 6 (let [result 2 inc false] (sample-macro [(+ result 3)]))))
  (is (= '(a b) (sample-macro a b)))
  (is (= '((throw (ex-info "unevaluated" {})) b c)
         (sample-macro (throw (ex-info "unevaluated" {})) b c))))

(declare sample-forward-left sample-forward-right)
(defn call-forward [] (sample-forward-left))
(def forward-before-definition
  (try (call-forward) (catch :undefined failure (ex-category failure))))
(defn sample-forward-left [] (sample-forward-right))
(defn sample-forward-right [] :ready)

(deftest declare-test []
  (is (= :undefined forward-before-definition))
  (is (= :ready (call-forward)))
  (is (= :ready (sample-forward-right))))

; Control and threading macros

(deftest when-test []
  (is (= :last (when true :first :last)))
  (is (= nil (when [])))
  (is (= nil (when nil (throw (ex-info "untaken" {})))))
  (is (= :truthy (when 0 :truthy))))

(deftest when-not-test []
  (is (= :last (when-not false :first :last)))
  (is (= :absent (when-not nil :absent)))
  (is (= nil (when-not false)))
  (is (= nil (when-not [] (throw (ex-info "untaken" {}))))))

(deftest if-not-test []
  (is (= :then (if-not false :then)))
  (is (= nil (if-not :truthy :then)))
  (is (= :else (if-not [] (throw (ex-info "untaken" {})) :else)))
  (is (= :then (if-not nil :then (throw (ex-info "untaken" {}))))))

(deftest cond-test []
  (is (= nil (cond)))
  (is (= nil (cond false :no nil :also-no)))
  (is (= :default (cond false :no :else :default)))
  (is (= :first
         (cond nil (throw (ex-info "untaken result" {}))
               [] :first
               (throw (ex-info "untaken test" {})) :too-late))))

(deftest and-test []
  (is (= true (and)))
  (is (= :single (and :single)))
  (is (= :last (and true [] :last)))
  (is (= false (and :first false (throw (ex-info "untaken" {})))))
  (is (= nil (and nil (throw (ex-info "untaken" {}))))))

(deftest or-test []
  (is (= nil (or)))
  (is (= false (or false)))
  (is (= false (or nil false)))
  (is (= [] (or false nil [] (throw (ex-info "untaken" {}))))))

(deftest if-let-test []
  (is (= 3 (if-let [[x] [3]] x)))
  (is (= [] (if-let [x []] x)))
  (is (= :else (if-let [x false] (throw (ex-info "untaken" {})) :else)))
  (is (= nil (if-let [x nil] x))))

(deftest when-let-test []
  (is (= 4 (when-let [{:keys [x]} {:x 3}] x (+ x 1))))
  (is (= [] (when-let [x []] x)))
  (is (= nil (when-let [x false] (throw (ex-info "untaken" {})))))
  (is (= nil (when-let [x nil] x))))

(deftest if-some-test []
  (is (= false (if-some [x false] x (throw (ex-info "untaken" {})))))
  (is (= 4 (if-some [[x] [4]] x)))
  (is (= :else (if-some [x nil] (throw (ex-info "untaken" {})) :else)))
  (is (= nil (if-some [x nil] x))))

(deftest when-some-test []
  (is (= false (when-some [x false] x)))
  (is (= 4 (when-some [{:keys [x]} {:x 3}] x (+ x 1))))
  (is (= [] (when-some [x []] x)))
  (is (= nil (when-some [x nil] (throw (ex-info "untaken" {}))))))

(deftest case-test []
  (is (= :group (case :b (:a :b) :group :c :single)))
  (is (= :symbol (case 'a a :symbol :default)))
  (is (= :double (case 1.0 1 :integer 1.0 :double :default)))
  (is (= :exact (case 1 1.0 :double 1 :exact :default)))
  (is (= :sequence (case '(1 2) [1 2] :sequence :default)))
  (is (= :default (case nil :a :solo :default)))
  (is (= :selected (case true false (throw (ex-info "untaken" {})) true :selected)))
  (let [failure (is (thrown? :no-match (case :unknown :a :solo)))]
    (is (= "no clause matches :unknown" (ex-message failure)))))

(deftest condp-test []
  (is (= :second (condp = 2 1 :first 2 :second :default)))
  (is (= :less (condp < 3 1 :less 3 :equal :default)))
  (is (= :default (condp = nil :a :solo :default)))
  (is (= 9 (condp (fn [k m] (get m k)) {:b 8} :a :missing :b :>> inc)))
  (is (= :selected (condp = false false :selected (throw (ex-info "untaken" {})))))
  (let [failure (is (thrown? :no-match (condp = 2 1 :first)))]
    (is (= "no clause matches 2" (ex-message failure)))))

(deftest comment-test []
  (is (= nil (comment)))
  (is (= nil (comment :ignored (throw (ex-info "untaken" {})))))
  (is (= :after (do (comment 1 2) :after))))

(deftest ->-test []
  (is (= :unchanged (-> :unchanged)))
  (is (= 7 (-> 2 inc (* 3) (- 2))))
  (is (= 2 (-> {:a [1 2]} (get :a) (nth 1))))
  (is (= [nil] (-> nil vector)))
  (is (= ["left" :right]
         (loop [left :start right nil]
           (if (= left :start) (-> :left name (recur :right)) [left right])))))

(deftest ->>-test []
  (is (= :unchanged (->> :unchanged)))
  (is (= 16 (->> 3 inc (- 20))))
  (is (= 9 (->> [1 2 3] (map inc) (reduce + 0))))
  (is (= [nil] (->> nil vector)))
  (is (= [:left "right"]
         (loop [left :start right nil]
           (if (= left :start) (->> :right name (recur :left)) [left right])))))

(deftest as->-test []
  (is (= 4 (as-> 4 value)))
  (is (= [:ok 3] (as-> {:a 2} value (get value :a) (inc value) [:ok value])))
  (is (= [nil] (as-> nil value [value])))
  (is (= nil (loop [x 0] (as-> x y (if y (recur nil) y))))))

(deftest some->-test []
  (is (= :unchanged (some-> :unchanged)))
  (is (= 3 (some-> {:a 2} (get :a) inc)))
  (is (= [false] (some-> false vector)))
  (is (= nil (some-> {} (get :missing) (+ (throw (ex-info "untaken" {}))))))
  (is (= nil (some-> nil inc)))
  (is (= nil (loop [x 0] (some-> (when-not x 0) recur))))
  (is (= nil (loop [x nil] (some-> (when-not x 0) recur)))))

(deftest some->>-test []
  (is (= :unchanged (some->> :unchanged)))
  (is (= 8 (some->> [2] first (- 10))))
  (is (= [false] (some->> false vector)))
  (is (= nil (some->> [] first (- (throw (ex-info "untaken" {}))))))
  (is (= nil (some->> nil inc)))
  (is (= nil (loop [x 0] (some->> (when-not x 0) recur))))
  (is (= nil (loop [x nil] (some->> (when-not x 0) recur)))))

(deftest cond->-test []
  (is (= :unchanged (cond-> :unchanged)))
  (is (= 5 (cond-> 1 true inc false (quot 0) true (+ 3))))
  (is (= [nil] (cond-> nil true vector)))
  (is (= 2 (let [value 1] (cond-> value true inc (= value 2) inc))))
  (is (= nil (loop [x 0] (cond-> nil x recur)))))

(deftest cond->>-test []
  (is (= :unchanged (cond->> :unchanged)))
  (is (= 7 (cond->> 2 true inc false (/ 0 0) true (- 10))))
  (is (= [nil] (cond->> nil true vector)))
  (is (= 2 (let [value 1] (cond->> value true inc (= value 2) inc))))
  (is (= nil (loop [x 0] (cond->> nil x recur)))))

; Truth, numbers and higher-order functions

(deftest true?-test []
  (is (true? true))
  (is (= false (true? false)))
  (is (= false (true? [])))
  (is (= false (true? nil))))

(deftest false?-test []
  (is (false? false))
  (is (= false (false? true)))
  (is (= false (false? [])))
  (is (= false (false? nil))))

(deftest boolean-test []
  (is (= false (boolean nil)))
  (is (= false (boolean false)))
  (is (= true (boolean true)))
  (is (= true (boolean 0)))
  (is (= true (boolean []))))

(deftest not=-test []
  (is (= false (not= 1)))
  (is (= false (not= 1 1)))
  (is (not= 1 1.0))
  (is (not= nil false))
  (is (not= 1 1 2 1))
  (is (= false (not= [1] '(1) [1])))
  (is (thrown? :arity (apply not= []))))

(deftest empty?-test []
  (is (empty? nil))
  (is (empty? '()))
  (is (empty? []))
  (is (empty? {}))
  (is (empty? #{}))
  (is (= false (empty? [nil])))
  (is (= false (empty? {:a nil})))
  (is (thrown? :type (empty? "abc"))))

(deftest not-empty-test []
  (is (= nil (not-empty nil)))
  (is (= nil (not-empty '())))
  (is (= nil (not-empty [])))
  (is (= nil (not-empty {})))
  (is (= nil (not-empty #{})))
  (is (list? (not-empty '(1))))
  (is (vector? (not-empty [1])))
  (is (= {:a nil} (not-empty {:a nil})))
  (is (= #{false} (not-empty #{false})))
  (is (thrown? :type (not-empty "abc"))))

(deftest zero?-test []
  (is (zero? 0))
  (is (zero? -0.0))
  (is (= false (zero? 1/2)))
  (is (thrown? :type (zero? nil))))

(deftest pos?-test []
  (is (pos? 1/2))
  (is (pos? 2.0))
  (is (= false (pos? 0)))
  (is (= false (pos? -1)))
  (is (thrown? :type (pos? nil))))

(deftest neg?-test []
  (is (neg? -1/2))
  (is (neg? -2.0))
  (is (= false (neg? -0.0)))
  (is (= false (neg? 1)))
  (is (thrown? :type (neg? nil))))

(deftest even?-test []
  (is (even? 0))
  (is (even? -2))
  (is (even? 9223372036854775808))
  (is (= false (even? -3)))
  (is (thrown? :type (even? 2.0)))
  (is (thrown? :type (even? nil))))

(deftest odd?-test []
  (is (odd? -3))
  (is (odd? 9223372036854775809))
  (is (= false (odd? 0)))
  (is (= false (odd? 2)))
  (is (thrown? :type (odd? 3/2)))
  (is (thrown? :type (odd? nil))))

(deftest inc-test []
  (is (= 1 (inc 0)))
  (is (= 3/2 (inc 1/2)))
  (is (= 2.5 (inc 1.5)))
  (is (= 9223372036854775808 (inc 9223372036854775807)))
  (is (thrown? :type (inc nil))))

(deftest dec-test []
  (is (= -1 (dec 0)))
  (is (= -1/2 (dec 1/2)))
  (is (= 0.5 (dec 1.5)))
  (is (= -9223372036854775809 (dec -9223372036854775808)))
  (is (thrown? :type (dec nil))))

(deftest max-test []
  (is (= 1/2 (max 1/2)))
  (is (= 2.5 (max 1 2.5)))
  (is (= 7/2 (max -9 7/2 0 3)))
  (is (thrown? :arity (apply max [])))
  (is (thrown? :type (max 1 nil)))
  (is (thrown? :type (max ##NaN nil))))

(deftest min-test []
  (is (= -1/2 (min -1/2)))
  (is (= -2.5 (min 1 -2.5)))
  (is (= -7/2 (min 9 -7/2 0 -3)))
  (is (thrown? :arity (apply min [])))
  (is (thrown? :type (min 1 nil)))
  (is (thrown? :type (min ##NaN nil))))

(deftest abs-test []
  (is (= 3 (abs 3)))
  (is (= 0 (abs 0)))
  (is (= 1/2 (abs -1/2)))
  (is (= 1.5 (abs -1.5)))
  (is (= 9223372036854775808 (abs -9223372036854775808)))
  (is (thrown? :type (abs nil))))

(deftest identity-test []
  (is (= nil (identity nil)))
  (is (= false (identity false)))
  (is (= {:a 1} (identity {:a 1})))
  (is (vector? (identity []))))

(deftest constantly-test []
  (let [f (constantly :fixed)]
    (is (= :fixed (f)))
    (is (= :fixed (f nil)))
    (is (= :fixed (f [] 1 2 3))))
  (is (= nil ((constantly nil) :anything))))

(deftest comp-test []
  (is (= nil ((comp) nil)))
  (is (= 3 ((comp inc) 2)))
  (is (= 8 ((comp inc *) 7)))
  (is (= 13 ((comp inc *) 3 4)))
  (is (= "8" ((comp str inc +) 3 4)))
  (is (= [:ok "8"] ((comp (fn [x] [:ok x]) str inc +) 3 4))))

(deftest partial-test []
  (is (= 6 ((partial +) 1 2 3)))
  (is (= 1 ((partial + 1))))
  (is (= 3 ((partial + 1) 2)))
  (is (= [nil :b :c] ((partial vector nil :b) :c)))
  (is (= 10 ((partial + 1 2 3) 4)))
  (is (= 21 ((partial + 1 2 3 4 5) 6))))

(deftest complement-test []
  (is (= true ((complement (constantly nil)))))
  (is (= false ((complement (constantly :truthy)))))
  (is (= false ((complement nil?) nil)))
  (is ((complement =) 1 2))
  (is ((complement =) 1 1 2 1))
  (is (= false ((complement =) 1 1 1 1))))

(deftest juxt-test []
  (is (= [nil] ((juxt identity) nil)))
  (is (= [0 1] ((juxt + *))))
  (is (= [3 8] ((juxt dec #(* 2 %)) 4)))
  (is (= [5 6 [2 3]] ((juxt + * vector) 2 3)))
  (is (= [10 24 [1 2 3 4] "1234"] ((juxt + * vector str) 1 2 3 4)))
  (is (vector? ((juxt +) 1))))

(deftest fnil-test []
  (testing "one substitution"
    (is (= [:a] ((fnil vector :a) nil)))
    (is (= [false nil] ((fnil vector :a) false nil)))
    (is (= [:a nil nil] ((fnil vector :a) nil nil nil)))
    (is (= [:a nil 3 4] ((fnil vector :a) nil nil 3 4)))
    (is (thrown? :arity ((fnil vector :a)))))
  (testing "two and three substitutions"
    (is (= [:a :b] ((fnil vector :a :b) nil nil)))
    (is (= [:a :b nil] ((fnil vector :a :b) nil nil nil)))
    (is (= [:a :b nil 4] ((fnil vector :a :b) nil nil nil 4)))
    (is (= [:a :b :c] ((fnil vector :a :b :c) nil nil nil)))
    (is (= [:a :b :c nil] ((fnil vector :a :b :c) nil nil nil nil)))))

(deftest every-pred-test []
  (let [positive (every-pred pos?)]
    (is (= true (positive)))
    (is (= true (positive 1)))
    (is (= false (positive 1 -2)))
    (is (= true (positive 1 2 3)))
    (is (= false (positive 1 2 3 -4)))
    (is (= false (positive -1 nil))))
  (is (= true ((every-pred pos? even?) 2 4)))
  (is (= false ((every-pred number? pos? even?) 3)))
  (is (= true ((every-pred number? integer? pos? even?) 2 4 6 8)))
  (is (= true ((every-pred identity) []))))

(deftest some-fn-test []
  (let [pick (some-fn (fn [x] (if (pos? x) x nil)))]
    (is (= nil (pick)))
    (is (= 2 (pick 2)))
    (is (= 2 (pick -1 2)))
    (is (= 3 (pick -1 -2 3)))
    (is (= 4 (pick -1 -2 -3 4)))
    (is (= 1 (pick 1 nil))))
  (is (= :found ((some-fn (constantly false) (constantly :found)) nil)))
  (is (= :third ((some-fn (constantly nil) (constantly false) (constantly :third)) 2)))
  (is (= :fourth ((some-fn (constantly nil) (constantly nil) (constantly false)
                           (constantly :fourth)) 2 4 6 8))))

; Strict sequences

(deftest map-test []
  (is (= '(2 3 4) (map inc '(1 2 3))))
  (is (= '(2 3 4) (map inc #{3 1 2})))
  (is (= '(:a :b) (map first {:b 2 :a 1})))
  (is (= '([:a 1] [:b 2]) (map identity {:b 2 :a 1})))
  (is (vector? (first (map identity {:a 1}))))
  (is (= '(11 22) (map + [1 2 3] '(10 20))))
  (is (= '([1 2 3] [4 5 6]) (map vector [1 4] #{5 2} '(3 6))))
  (is (= '(1111) (map + '(1 2) [10] #{200 100} [1000 2000])))
  (is (= '() (map inc nil)))
  (is (= '() (map inc [])))
  (is (= '() (map 1 [])))
  (is (= '() (map + [1 2] nil)))
  (is (list? (map inc [1])))
  (is (thrown? :arity (apply map [inc])))
  (is (thrown? :type (map inc "abc")))
  (is (thrown? :user (map (fn [x] (throw (ex-info "strict map" {:x x}))) [1]))))

(deftest mapv-test []
  (is (= [2 3] (mapv inc '(1 2))))
  (is (= [2 3] (mapv inc [1 2])))
  (is (= [2 3] (mapv inc #{2 1})))
  (is (= [:a :b] (mapv first {:b 2 :a 1})))
  (is (= [11 22] (mapv + [1 2] '(10 20 30))))
  (is (= [111 222] (mapv + [1 2] '(10 20) #{200 100})))
  (is (= [1111] (mapv + [1 2] '(10 20) #{200 100} [1000])))
  (is (= [] (mapv inc nil)))
  (is (= [] (mapv + [1] [])))
  (is (vector? (mapv inc nil)))
  (is (thrown? :arity (apply mapv [inc]))))

(deftest map-indexed-test []
  (is (= '([0 :a] [1 :b]) (map-indexed vector '(:a :b))))
  (is (= '([0 1] [1 2]) (map-indexed vector #{2 1})))
  (is (= '([0 [:a 1]] [1 [:b 2]]) (map-indexed vector {:b 2 :a 1})))
  (is (= '() (map-indexed vector [])))
  (is (= '() (map-indexed vector nil)))
  (is (list? (map-indexed vector [:a])))
  (is (thrown? :arity (apply map-indexed [vector]))))

(deftest filter-test []
  (is (= '(2 4) (filter even? '(1 2 3 4))))
  (is (= '(2 4) (filter even? #{4 1 2})))
  (is (= '([:b 2] [:c 4]) (filter (fn [entry] (even? (val entry))) {:c 4 :a 1 :b 2})))
  (is (= '([] 0) (filter identity [nil false [] 0])))
  (is (= '() (filter even? [])))
  (is (= '() (filter even? nil)))
  (is (list? (filter even? [2])))
  (is (thrown? :arity (apply filter [even?])))
  (is (thrown? :user (filter (fn [x] (throw (ex-info "strict filter" {:x x}))) [1]))))

(deftest filterv-test []
  (is (= [2 4] (filterv even? '(1 2 3 4))))
  (is (= [2 4] (filterv even? [1 2 3 4])))
  (is (= [2 4] (filterv even? #{4 1 2})))
  (is (= [[:b 2]] (filterv (fn [entry] (even? (val entry))) {:b 2 :a 1})))
  (is (= [] (filterv even? [])))
  (is (= [] (filterv even? nil)))
  (is (vector? (filterv even? [2]))))

(deftest remove-test []
  (is (= '(1 3) (remove even? '(1 2 3 4))))
  (is (= '(1 3) (remove even? #{3 2 1})))
  (is (= '([:a 1]) (remove (fn [entry] (even? (val entry))) {:b 2 :a 1})))
  (is (= '(nil false) (remove identity [nil false 0])))
  (is (= '() (remove even? [])))
  (is (= '() (remove even? nil)))
  (is (list? (remove even? [1])))
  (is (thrown? :arity (apply remove [even?]))))

(deftest keep-test []
  (is (= '(false :ok) (keep identity '(nil false :ok))))
  (is (= '(false :ok) (keep identity #{:ok false nil})))
  (is (= '(false 2) (keep val {:c 2 :a nil :b false})))
  (is (= '() (keep identity [])))
  (is (= '() (keep identity nil)))
  (is (list? (keep identity [1])))
  (is (thrown? :arity (apply keep [identity]))))

(deftest keep-indexed-test []
  (let [pick (fn [index value] (if (even? index) value nil))]
    (is (= '(:a false) (keep-indexed pick '(:a :b false))))
    (is (= '(:a false) (keep-indexed pick [:a :b false])))
    (is (= '([:a 1] [:c 3]) (keep-indexed pick {:c 3 :a 1 :b 2})))
    (is (= '(1 3) (keep-indexed pick #{3 1 2})))
    (is (= '() (keep-indexed pick [])))
    (is (= '() (keep-indexed pick nil)))
    (is (list? (keep-indexed pick [1])))
    (is (thrown? :arity (apply keep-indexed [pick])))))

(deftest mapcat-test []
  (is (= '(1 1 2 2) (mapcat (fn [x] [x x]) '(1 2))))
  (is (= '(1 2) (mapcat identity [[1] nil '(2) []])))
  (is (= '(:a 1 :b 2) (mapcat identity {:b 2 :a 1})))
  (is (= '(1 1 2 2) (mapcat (fn [x] [x x]) #{2 1})))
  (is (= '(1 10 2 20) (mapcat vector [1 2 3] '(10 20))))
  (is (= '(1 10 100) (mapcat vector [1 2] '(10 20) #{100})))
  (is (= '() (mapcat identity [])))
  (is (= '() (mapcat identity nil)))
  (is (list? (mapcat vector [1])))
  (is (thrown? :arity (apply mapcat [identity]))))

(deftest take-test []
  (is (= '(1 2) (take 2 '(1 2 3))))
  (is (= '(1 2) (take 5 [1 2])))
  (is (= '([:a 1]) (take 1 {:b 2 :a 1})))
  (is (= '(1 2) (take 2 #{3 1 2})))
  (is (= '() (take 0 [1])))
  (is (= '() (take -1 [1])))
  (is (= '() (take 2 [])))
  (is (= '() (take 2 nil)))
  (is (list? (take 2 [1 2 3])))
  (is (thrown? :type (take 1/2 [1])))
  (is (thrown? :arity (apply take [2]))))

(deftest drop-test []
  (is (= '(2 3) (drop 1 '(1 2 3))))
  (is (= '(1 2) (drop 0 [1 2])))
  (is (= '(1 2) (drop -1 [1 2])))
  (is (= '([:b 2]) (drop 1 {:b 2 :a 1})))
  (is (= '(2 3) (drop 1 #{3 1 2})))
  (is (= '() (drop 5 [1 2])))
  (is (= '() (drop 1 [])))
  (is (= '() (drop 1 nil)))
  (is (list? (drop 0 [1])))
  (is (thrown? :type (drop 1.0 [1])))
  (is (thrown? :arity (apply drop [1]))))

(deftest take-while-test []
  (is (= '(2 4) (take-while even? '(2 4 1 6))))
  (is (= '([:a 2]) (take-while (fn [entry] (even? (val entry))) {:b 1 :a 2})))
  (is (= '(1 2) (take-while (fn [x] (< x 3)) #{3 1 2})))
  (is (= '() (take-while even? [1 2])))
  (is (= '() (take-while even? [])))
  (is (= '() (take-while even? nil)))
  (is (list? (take-while even? [2 4 1 nil])))
  (is (thrown? :arity (apply take-while [even?]))))

(deftest drop-while-test []
  (is (= '(1 6) (drop-while even? '(2 4 1 6))))
  (is (= '([:b 1]) (drop-while (fn [entry] (even? (val entry))) {:b 1 :a 2})))
  (is (= '(3 4) (drop-while (fn [x] (< x 3)) #{3 1 4 2})))
  (is (= '(1 nil) (drop-while even? [1 nil])))
  (is (= '() (drop-while even? [2 4])))
  (is (= '() (drop-while even? [])))
  (is (= '() (drop-while even? nil)))
  (is (list? (drop-while even? [2 1]))))

(deftest take-last-test []
  (is (= '(3 4) (take-last 2 '(1 2 3 4))))
  (is (= '(1 2) (take-last 5 [1 2])))
  (is (= '([:b 2]) (take-last 1 {:b 2 :a 1})))
  (is (= '(2 3) (take-last 2 #{3 1 2})))
  (is (= 0 (count (take-last 0 [1 2]))))
  (is (= 0 (count (take-last -1 [1 2]))))
  (is (= 0 (count (take-last 2 []))))
  (is (= 0 (count (take-last 2 nil))))
  (is (list? (take-last 2 [1 2 3])))
  (is (thrown? :type (take-last 1/2 [1]))))

(deftest drop-last-test []
  (is (= '(1 2) (drop-last '(1 2 3))))
  (is (= '(1 2) (drop-last 2 [1 2 3 4])))
  (is (= '([:a 1]) (drop-last {:b 2 :a 1})))
  (is (= '(1 2) (drop-last 1 #{3 1 2})))
  (is (= '(1 2) (drop-last 0 [1 2])))
  (is (= '(1 2) (drop-last -1 [1 2])))
  (is (= '() (drop-last 4 [1 2])))
  (is (= '() (drop-last [])))
  (is (= '() (drop-last nil)))
  (is (list? (drop-last [1 2])))
  (is (thrown? :type (drop-last 1.0 [1]))))

(deftest take-nth-test []
  (is (= '(1 3 5) (take-nth 2 '(1 2 3 4 5))))
  (is (= '(1 2) (take-nth 1 [1 2])))
  (is (= '([:a 1] [:c 3]) (take-nth 2 {:c 3 :a 1 :b 2})))
  (is (= '(1 3) (take-nth 2 #{3 1 2})))
  (is (= '() (take-nth 2 [])))
  (is (= '() (take-nth 2 nil)))
  (is (list? (take-nth 5 [1 2])))
  (is (thrown? :type (take-nth 1.0 [1])))
  (is (thrown? :arity (apply take-nth [2]))))

(deftest nthrest-test []
  (is (= '(2 3) (nthrest '(1 2 3) 1)))
  (is (= '(1 2) (nthrest '(1 2) 0)))
  (is (= '(1 2) (nthrest '(1 2) -1)))
  (is (= '([:b 2]) (nthrest {:b 2 :a 1} 1)))
  (is (= '(2 3) (nthrest #{3 1 2} 1)))
  (is (= '() (nthrest [1 2] 3)))
  (is (= '() (nthrest [] 1)))
  (is (= 0 (count (nthrest nil 1))))
  (is (list? (nthrest [1 2 3] 1)))
  (is (thrown? :type (nthrest [1] 1/2))))

(deftest split-at-test []
  (let [result (split-at 2 [1 2 3])]
    (is (= '[(1 2) (3)] result))
    (is (vector? result))
    (is (list? (first result)))
    (is (list? (second result))))
  (is (= '[() (1 2)] (split-at 0 '(1 2))))
  (is (= '[(1 2) ()] (split-at 3 #{2 1})))
  (is (= '[([:a 1]) ([:b 2])] (split-at 1 {:b 2 :a 1})))
  (is (= '[() ()] (split-at 2 [])))
  (is (= '[() ()] (split-at 2 nil)))
  (is (thrown? :type (split-at 1.0 [1]))))

(deftest split-with-test []
  (let [result (split-with even? [2 4 1 6])]
    (is (= '[(2 4) (1 6)] result))
    (is (vector? result))
    (is (list? (first result)))
    (is (list? (second result))))
  (is (= '[() (1 2)] (split-with even? '(1 2))))
  (is (= '[(1 2) ()] (split-with pos? #{2 1})))
  (is (= '[([:a 2]) ([:b 1])]
         (split-with (fn [entry] (even? (val entry))) {:b 1 :a 2})))
  (is (= '[() ()] (split-with even? [])))
  (is (= '[() ()] (split-with even? nil))))

(deftest range-test []
  (is (= '(0 1 2 3) (range 4)))
  (is (= '(2 3 4) (range 2 5)))
  (is (= '(2 4 6) (range 2 7 2)))
  (is (= '(5 3 1) (range 5 0 -2)))
  (is (= '(0 1/2 1) (range 0 3/2 1/2)))
  (is (= '(0.0 0.5 1.0) (range 0.0 1.5 0.5)))
  (is (= '() (range 0)))
  (is (= '() (range 4 2)))
  (is (= '() (range 0 4 -1)))
  (is (list? (range 4)))
  (is (thrown? :arithmetic (range 1.0 1.0000000000000002 1.0e-16)))
  (is (thrown? :arithmetic (range 9007199254740992.0 9007199254740994.0 1.0)))
  (is (thrown? :arity (apply range [])))
  (is (thrown? :type (range nil))))

(deftest repeat-test []
  (is (= '(:a :a :a) (repeat 3 :a)))
  (is (= '(nil nil) (repeat 2 nil)))
  (is (= '([] []) (repeat 2 [])))
  (is (= '() (repeat 0 :a)))
  (is (= '() (repeat -1 :a)))
  (is (list? (repeat 0 :a)))
  (is (thrown? :type (repeat 1/2 :x)))
  (is (thrown? :arity (apply repeat [:a]))))

(deftest partition-test []
  (let [result (partition 2 [1 2 3 4 5])]
    (is (= '((1 2) (3 4)) result))
    (is (list? result))
    (is (list? (first result))))
  (is (= '((1 2) (2 3) (3 4)) (partition 2 1 '(1 2 3 4))))
  (is (= '((1 2) (4 5)) (partition 2 3 #{5 3 1 4 2})))
  (is (= '(([:a 1] [:b 2])) (partition 2 {:b 2 :a 1})))
  (is (= '() (partition 2 [1])))
  (is (= '() (partition 2 [])))
  (is (= '() (partition 2 nil)))
  (is (thrown? :type (partition 1/2 [1])))
  (is (thrown? :type (partition 1.0 1 [1])))
  (is (thrown? :type (partition 1 1/2 [1])))
  (is (thrown? :arity (apply partition [2 2 [0] [1 2 3]]))))

(deftest partition-all-test []
  (let [result (partition-all 2 [1 2 3 4 5])]
    (is (= '((1 2) (3 4) (5)) result))
    (is (list? result))
    (is (list? (first result))))
  (is (= '((1 2) (2 3) (3)) (partition-all 2 1 '(1 2 3))))
  (is (= '((1 2) (4)) (partition-all 2 3 #{4 3 1 2})))
  (is (= '(([:a 1] [:b 2]) ([:c 3])) (partition-all 2 {:c 3 :b 2 :a 1})))
  (is (= '() (partition-all 2 [])))
  (is (= '() (partition-all 2 nil)))
  (is (thrown? :type (partition-all 1.0 [1])))
  (is (thrown? :type (partition-all 1/2 1 [1])))
  (is (thrown? :type (partition-all 1 1.0 [1])))
  (is (thrown? :arity (apply partition-all [2]))))

(deftest partition-by-test []
  (let [result (partition-by odd? [1 3 2 4 5 6])]
    (is (= '((1 3) (2 4) (5) (6)) result))
    (is (list? result))
    (is (list? (first result))))
  (is (= '((1 1) (2) (1)) (partition-by identity '(1 1 2 1))))
  (is (= '((1 2) (3 4)) (partition-by (fn [x] (< x 3)) #{4 3 1 2})))
  (is (= '(([:a 1] [:b 1]) ([:c 2])) (partition-by val {:c 2 :a 1 :b 1})))
  (is (= '() (partition-by identity [])))
  (is (= '() (partition-by identity nil)))
  (is (thrown? :arity (apply partition-by [odd?]))))

(deftest group-by-test []
  (let [groups (group-by odd? [1 2 3 4])]
    (is (= {true [1 3] false [2 4]} groups))
    (is (map? groups))
    (is (vector? (get groups true))))
  (is (= {1 [1 1] 2 [2]} (group-by identity '(1 2 1))))
  (is (= {true [1 3] false [2 4]} (group-by odd? #{4 3 1 2})))
  (is (= {1 [[:a 1] [:b 1]] 2 [[:c 2]]} (group-by val {:c 2 :a 1 :b 1})))
  (is (= {} (group-by identity [])))
  (is (= {} (group-by identity nil))))

(deftest frequencies-test []
  (is (= {:a 2 :b 1} (frequencies '(:a :b :a))))
  (is (= {nil 2 false 1 1 1 1.0 1} (frequencies [nil false nil 1 1.0])))
  (is (= {1 1 2 1} (frequencies #{2 1})))
  (is (= {[:a 1] 1 [:b 2] 1} (frequencies {:b 2 :a 1})))
  (is (= {} (frequencies [])))
  (is (= {} (frequencies nil))))

(deftest distinct-test []
  (is (= '(:b :a nil false) (distinct '(:b :a :b nil nil false))))
  (is (= '(1 1.0) (distinct [1 1.0 1])))
  (is (= '([1]) (distinct '([1] (1)))))
  (is (= '(1 2) (distinct #{2 1})))
  (is (= '([:a 1] [:b 1]) (distinct {:b 1 :a 1})))
  (is (= '() (distinct [])))
  (is (= '() (distinct nil)))
  (is (list? (distinct [1])))
  (is (thrown? :not-orderable (distinct [inc])))
  (is (thrown? :arity (apply distinct []))))

(deftest dedupe-test []
  (is (= '(:a :b :a) (dedupe '(:a :a :b :b :a))))
  (is (= '(nil false nil 1 1.0) (dedupe [nil nil false nil 1 1.0 1.0])))
  (is (= '(1 2) (dedupe #{2 1})))
  (is (= '([:a 1] [:b 1]) (dedupe {:b 1 :a 1})))
  (is (= '() (dedupe [])))
  (is (= '() (dedupe nil)))
  (is (list? (dedupe [1])))
  (is (thrown? :arity (apply dedupe []))))

(deftest interleave-test []
  (is (= '() (interleave)))
  (is (= '(1 2) (interleave [1 2])))
  (is (= '(1 :a 2 :b) (interleave '(1 2 3) [:a :b])))
  (is (= '(1 :a [:a 1] 2 :b [:b 2])
         (interleave #{2 1} [:a :b] {:b 2 :a 1})))
  (is (= '() (interleave [] [1])))
  (is (= '() (interleave nil [1])))
  (is (list? (interleave [1] [2]))))

(deftest interpose-test []
  (is (= '(1 :sep 2 :sep 3) (interpose :sep '(1 2 3))))
  (is (= '(1 nil 2) (interpose nil [1 2])))
  (is (= '(1 :sep 2) (interpose :sep #{2 1})))
  (is (= '([:a 1] :sep [:b 2]) (interpose :sep {:b 2 :a 1})))
  (is (= '(1) (interpose :sep [1])))
  (is (= '() (interpose :sep [])))
  (is (= '() (interpose :sep nil)))
  (is (list? (interpose :sep [1 2])))
  (is (thrown? :arity (apply interpose [:sep]))))

(deftest flatten-test []
  (is (= '(1 2 3 nil false) (flatten '(1 [2 (3)] () [] nil false))))
  (is (= '(1 {:a [2]} #{3} "abc") (flatten [1 {:a [2]} #{3} "abc"])))
  (is (= '() (flatten [])))
  (is (= '() (flatten nil)))
  (is (list? (flatten [[1]]))))

(deftest some-test []
  (is (= :hit (some identity '(nil false :hit :later))))
  (is (= 2 (some (fn [x] (if (even? x) x nil)) #{4 1 2})))
  (is (= :hit (some val {:c :later :a false :b :hit})))
  (is (= :hit (some (fn [x] (if (= x 1) :hit (throw (ex-info "untaken" {})))) [1 2])))
  (is (= nil (some even? [1 3])))
  (is (= nil (some even? [])))
  (is (= nil (some even? nil))))

(deftest every?-test []
  (is (= true (every? even? '(2 4))))
  (is (= true (every? even? #{4 2})))
  (is (= true (every? (fn [entry] (even? (val entry))) {:b 4 :a 2})))
  (is (= true (every? identity [0 []])))
  (is (= false (every? even? [1 nil])))
  (is (= true (every? even? [])))
  (is (= true (every? even? nil))))

(deftest not-any?-test []
  (is (= true (not-any? even? '(1 3))))
  (is (= false (not-any? even? [2 nil])))
  (is (= false (not-any? even? #{3 2 1})))
  (is (= false (not-any? val {:b 4 :a nil})))
  (is (= true (not-any? even? [])))
  (is (= true (not-any? even? nil))))

(deftest not-every?-test []
  (is (= true (not-every? even? '(2 3))))
  (is (= true (not-every? even? [1 nil])))
  (is (= false (not-every? even? #{4 2})))
  (is (= true (not-every? val {:b 4 :a false})))
  (is (= false (not-every? even? [])))
  (is (= false (not-every? even? nil))))

(deftest into-test []
  (is (= '(3 2 1) (into '(1) [2 3])))
  (is (= '(2 1) (into nil [1 2])))
  (is (= [1 2 3] (into [1] '(2 3))))
  (is (= [1 2 3] (into [1] #{3 2})))
  (is (= [[:a 1] [:b 2]] (into [] {:b 2 :a 1})))
  (is (= #{1 2} (into #{1} [2 1 2])))
  (is (= {:a 2 :b 3} (into {:a 1} [[:a 2] {:b 3}])))
  (is (= {:a 1 :b 2} (into {:a 1} {:b 2})))
  (is (= [] (into [] [])))
  (is (= [] (into [] nil)))
  (is (= nil (into nil nil)))
  (is (vector? (into [] '(1))))
  (is (list? (into '() [1])))
  (is (thrown? :type (into {} '((:a 1)))))
  (is (thrown? :arity (apply into [[]])))
  (is (thrown? :arity (apply into [[] identity [1]]))))

(deftest empty-test []
  (is (= '() (empty '(1 2))))
  (is (= [] (empty [1 2])))
  (is (= {} (empty {:a 1})))
  (is (= #{} (empty #{1})))
  (is (= nil (empty nil)))
  (is (list? (empty '())))
  (is (vector? (empty [])))
  (is (map? (empty {})))
  (is (set? (empty #{})))
  (is (thrown? :type (empty "abc"))))

(deftest sort-by-test []
  (is (= '([:first 1] [:second 1] [:third 2])
         (sort-by second [[:third 2] [:first 1] [:second 1]])))
  (is (= '(:a :long :longer) (sort-by (comp count name) '(:longer :long :a))))
  (is (= '([:b 1] [:a 2]) (sort-by val {:b 1 :a 2})))
  (is (= '(3 2 1) (sort-by identity > #{3 1 2})))
  (is (= '(3 2 1) (sort-by identity (fn [a b] (compare b a)) [1 3 2])))
  (is (= '([:integer 1] [:double 1.0] [:next 3/2] [:keyword :a])
         (sort-by second [[:keyword :a] [:next 3/2] [:double 1.0] [:integer 1]])))
  (is (= '() (sort-by identity [])))
  (is (= '() (sort-by identity nil)))
  (is (list? (sort-by identity [1]))))

(deftest min-key-test []
  (is (= [:only 4] (min-key second [:only 4])))
  (is (= [:b 2] (min-key second [:a 4] [:b 2])))
  (is (= [:tie 2] (min-key second [:a 4] [:b 2] [:tie 2] [:c 3])))
  (is (= :aa (min-key identity :cc :aa :bb)))
  (is (= 1 (min-key identity 1.0 1)))
  (is (= nil (min-key identity :a nil false)))
  (is (thrown? :arity (apply min-key [identity]))))

(deftest max-key-test []
  (is (= [:only 4] (max-key second [:only 4])))
  (is (= [:a 4] (max-key second [:a 4] [:b 2])))
  (is (= [:tie 4] (max-key second [:a 4] [:b 2] [:tie 4] [:c 3])))
  (is (= :cc (max-key identity :cc :aa :bb)))
  (is (= 1.0 (max-key identity 1.0 1)))
  (is (= false (max-key identity nil false)))
  (is (thrown? :arity (apply max-key [identity]))))

(deftest reductions-test []
  (is (= '(1 3 6) (reductions + '(1 2 3))))
  (is (= '(10 11 13 16) (reductions + 10 [1 2 3])))
  (is (= '(1 3 6) (reductions + #{3 1 2})))
  (is (= '([] [:a] [:a :b])
         (reductions (fn [acc entry] (conj acc (key entry))) [] {:b 2 :a 1})))
  (is (= '(0) (reductions + [])))
  (is (= '(0) (reductions + nil)))
  (is (= '(:init) (reductions + :init [])))
  (is (= '(:init) (reductions + :init nil)))
  (is (list? (reductions + [1]))))

(deftest zipmap-test []
  (is (= {:a 1 :b 2} (zipmap '(:a :b) [1 2 3])))
  (is (= {:a 1 :b 2} (zipmap [:a :b :c] '(1 2))))
  (is (= {:a 1 :b 2} (zipmap #{:b :a} #{2 1})))
  (is (= {[:a 1] :value} (zipmap {:a 1} [:value])))
  (is (= {:a 2} (zipmap [:a :a] [1 2])))
  (is (= {:a nil} (zipmap [:a] [nil])))
  (is (= {} (zipmap [] [1])))
  (is (= {} (zipmap [:a] nil)))
  (is (= {} (zipmap nil nil))))

; Maps and associative values

(deftest key-test []
  (is (= :a (key [:a 7])))
  (is (= :a (key (first {:b 2 :a 1}))))
  (is (= nil (key [nil :value])))
  (is (thrown? :type (key [])))
  (is (thrown? :type (key nil))))

(deftest val-test []
  (is (= 7 (val [:a 7])))
  (is (= 1 (val (first {:b 2 :a 1}))))
  (is (= nil (val [:a nil])))
  (is (thrown? :type (val [])))
  (is (thrown? :type (val nil))))

(deftest find-test []
  (is (= [:a nil] (find {:a nil} :a)))
  (is (= [1 false] (find [:a false] 1)))
  (is (= nil (find [:a] 2)))
  (is (= nil (find {:a 1} :missing)))
  (is (= nil (find {} :a)))
  (is (= nil (find [] 0)))
  (is (= nil (find nil :a)))
  (is (vector? (find {:a 1} :a))))

(deftest get-in-test []
  (is (= 7 (get-in {:rows [{:value 7}]} [:rows 0 :value])))
  (is (= false (get-in [{:value false}] '(0 :value) :missing)))
  (is (= nil (get-in {:a nil} [:a] :missing)))
  (is (= nil (get-in {:a {}} [:a :b])))
  (is (= :missing (get-in {:a {}} [:a :b] :missing)))
  (is (= :missing (get-in {:a [1]} [:a 2] :missing)))
  (is (= :missing (get-in nil [:a] :missing)))
  (is (= {:a 1} (get-in {:a 1} [])))
  (is (= {:a 1} (get-in {:a 1} nil))))

(deftest assoc-in-test []
  (is (= {:rows [{:value 7 :keep true}]}
         (assoc-in {:rows [{:value 1 :keep true}]} [:rows 0 :value] 7)))
  (is (= [{:a 1 :b 2}] (assoc-in [{:a 1}] '(0 :b) 2)))
  (is (= {:a {:b 7}} (assoc-in {} [:a :b] 7)))
  (is (= {:a {:b nil}} (assoc-in nil [:a :b] nil)))
  (is (= {nil 7} (assoc-in {} [] 7)))
  (is (= {nil 7} (assoc-in nil nil 7))))

(deftest update-test []
  (is (= {:a 2 :b 7} (update {:a 1 :b 7} :a inc)))
  (is (= [1 5] (update [1 2] 1 + 3)))
  (is (= {:a 6} (update {:a 1} :a + 2 3)))
  (is (= {:a 10} (update {:a 1} :a + 2 3 4)))
  (is (= {:a 15} (update {:a 1} :a + 2 3 4 5)))
  (is (= {:a [nil]} (update {} :a vector)))
  (is (= {:a [nil :added]} (update nil :a vector :added))))

(deftest update-in-test []
  (is (= {:a {:b 2 :keep true}} (update-in {:a {:b 1 :keep true}} [:a :b] inc)))
  (is (= [{:a 4}] (update-in [{:a 1}] '(0 :a) + 3)))
  (is (= {:a {:b 6}} (update-in {:a {:b 1}} [:a :b] + 2 3)))
  (is (= {:a {:b 10}} (update-in {:a {:b 1}} [:a :b] + 2 3 4)))
  (is (= {:a {:b 15}} (update-in {:a {:b 1}} [:a :b] + 2 3 4 5)))
  (is (= {:a {:b [nil]}} (update-in {} [:a :b] vector)))
  (is (= {:a [nil :added]} (update-in nil [:a] vector :added)))
  (is (= {nil [nil]} (update-in {} [] vector)))
  (is (= {nil [nil]} (update-in nil nil vector))))

(deftest merge-test []
  (is (= nil (merge)))
  (is (= nil (merge nil nil)))
  (is (= {} (merge {})))
  (is (= {:a 1} (merge {:a 1})))
  (is (= {:a 2 :b 3} (merge {:a 1} {:a 2 :b 3})))
  (is (= {:a nil :b 3} (merge nil {:a 1} {:a 2 :b 3} nil {} {:a nil}))))

(deftest merge-with-test []
  (is (= nil (merge-with +)))
  (is (= nil (merge-with + nil nil)))
  (is (= {} (merge-with + {})))
  (is (= {:a 1} (merge-with + {:a 1})))
  (is (= {:a 5 :b 9} (merge-with + {:a 1 :b 9} {:a 4})))
  (is (= {:a 5 :b 9} (merge-with - nil {:a 10 :b 9} {:a 3} {} {:a 2})))
  (is (= {:a [nil false]} (merge-with vector {:a nil} {:a false}))))

(deftest select-keys-test []
  (is (= {:a 1 :c nil} (select-keys {:a 1 :b 2 :c nil} [:c :missing :a])))
  (is (= {:a 1} (select-keys {:a 1 :b 2} '(:a :a))))
  (is (= {:a 1 :b 2} (select-keys {:a 1 :b 2} #{:b :a})))
  (is (= {[:a 1] :selected} (select-keys {[:a 1] :selected} {:a 1})))
  (is (= {1 :b} (select-keys [:a :b] [1 9])))
  (is (= {} (select-keys {} [:a])))
  (is (= {} (select-keys nil [:a])))
  (is (= {} (select-keys {:a 1} [])))
  (is (= {} (select-keys {:a 1} nil)))
  (is (thrown? :type (select-keys 0 nil))))

(deftest update-vals-test []
  (is (= {:a 2 :b 3} (update-vals {:b 2 :a 1} inc)))
  (is (= {:a [nil] :b [false]} (update-vals {:a nil :b false} vector)))
  (is (= {} (update-vals {} inc)))
  (is (= {} (update-vals nil inc)))
  (is (map? (update-vals {:a 1} inc))))

(deftest update-keys-test []
  (is (= {"a" 1 "b" 2} (update-keys {:b 2 :a 1} name)))
  (is (= {2 :value} (update-keys {1 :value} inc)))
  (is (= {} (update-keys {} name)))
  (is (= {} (update-keys nil name)))
  (is (map? (update-keys {:a 1} name))))

(deftest reduce-kv-test []
  (let [record-entry (fn [acc k v] (conj acc [k v]))]
    (is (= [[:a 1] [:b 2]] (reduce-kv record-entry [] {:b 2 :a 1})))
    (is (= [[0 :a] [1 :b]] (reduce-kv record-entry [] [:a :b])))
    (is (= :init (reduce-kv record-entry :init {})))
    (is (= :init (reduce-kv record-entry :init [])))
    (is (= :init (reduce-kv record-entry :init nil))))
  (is (= 16 (reduce-kv (fn [acc k v] (+ acc k v)) 10 {1 2 3 0}))))

; Comprehensions and metadata

(deftest for-test []
  (testing "one or several bindings in sequence order"
    (is (= '(2 3) (for [x '(1 2)] (inc x))))
    (is (= '([:a 1] [:b 2]) (for [[k v] {:b 2 :a 1}] [k v])))
    (is (= '(1 2 3) (for [x #{3 1 2}] x)))
    (is (= '([1 :a] [1 :b] [2 :a] [2 :b]) (for [x [1 2] y [:a :b]] [x y])))
    (is (= '([1 0] [2 0] [2 1]) (for [x [1 2] y (range x)] [x y])))
    (is (= '() (for [x []] x)))
    (is (= '() (for [x nil] x)))
    (is (list? (for [x [1]] x))))
  (testing "modifiers"
    (is (= '([1 2] [2 3])
           (for [x [1 2] :let [[a b] [x (inc x)]]] [a b])))
    (is (= '(2 4) (for [x [1 2 3 4] :when (even? x)] x)))
    (is (= '(1 2) (for [x [1 2 5 3] :while (< x 4)] x)))
    (is (= '([2 2 4] [3 1 4] [3 3 6])
           (for [x [2 3]
                 y [1 2 3 4 0]
                 :let [sum (+ x y)]
                 :while (< y 4)
                 :when (even? sum)]
             [x y sum]))))
  (is (thrown? :type (for [x "abc"] x)))
  (is (thrown? :user (for [x [1]] (throw (ex-info "strict for" {:x x}))))))

(deftest vary-meta-test []
  (let [original (with-meta [1 2] {:existing true})
        updated (vary-meta original assoc :added 7)]
    (is (= [1 2] updated))
    (is (vector? updated))
    (is (= {:existing true :added 7} (meta updated)))
    (is (= {:existing true} (meta original)))
    (is (= nil (meta (vary-meta original (constantly nil))))))
  (is (= {:tag true} (meta (vary-meta 'sample assoc :tag true))))
  (is (= {:a 1 :b 2} (meta (vary-meta [] assoc :a 1 :b 2))))
  (is (= {} (meta (vary-meta {} (constantly {})))))
  (is (thrown? :type (vary-meta nil identity))))

(deftest sequence-input-types-test []
  (is (thrown? :type (first "abc")))
  (is (thrown? :type (take 1 "abc")))
  (is (thrown? :type (reduce + 0 "abc")))
  (is (= false (= 1 1.0))))

(deftest long-sequences-test []
  (let [items (range 100000)]
    (is (= 100000 (count (map inc items))))
    (is (= 4999950000 (reduce + items)))
    (is (= 100000 (count (into [] items))))
    (is (= 50000 (count (filter even? items))))))
