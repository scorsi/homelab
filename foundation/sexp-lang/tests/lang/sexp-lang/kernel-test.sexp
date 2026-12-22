(ns sexp-lang.kernel-test {:sexp-lang/core false})

(def check
  (fn* [condition message]
    (if condition nil (throw (ex-info message {})))))

; Types, equality and order

(def ^:test type-test
  (fn* []
    (check (= :nil (type nil)) "nil has its own type")
    (check (= :ratio (type 3/2)) "a non-integral exact ratio has type :ratio")
    (check (= :vector (type [1])) "a vector has type :vector")
    (check (= :function (type +)) "a native has type :function")))

(def ^:test equality-test
  (fn* []
    (check (= [1 2] '(1 2)) "equal lists and vectors compare structurally")
    (check (= false (= 1 1.0)) "an exact integer differs from a double")
    (check (= false (= 0.0 -0.0)) "signed double zeros differ under equality")
    (check (= false (= ##NaN ##NaN)) "NaN is not equal to itself")))

(def ^:test compare-test
  (fn* []
    (check (= -1 (compare nil false)) "nil precedes booleans")
    (check (= -1 (compare 1 1.0)) "an exact number precedes an equal-valued double")
    (check (= 0 (compare '(1) [1])) "equal sequences have canonical comparison zero")
    (check (= 1 (compare :example/a :z)) "namespaced keywords follow unqualified keywords")
    (check (= :not-orderable
              (try (compare [1] [##NaN])
                   (catch :not-orderable failure (ex-category failure))))
           "comparison checks orderability inside collections")))

(def ^:test identical?-test
  (fn* []
    (let* [f (fn* [] nil)]
      (check (identical? f f) "a closure is identical to itself")
      (check (= false (identical? f (fn* [] nil))) "separate closures differ"))
    (check (identical? [1] '(1)) "data identity follows equality")))

; Numbers

(def ^:test arithmetic-test
  (fn* []
    (check (= 0 (+)) "addition has zero as its identity")
    (check (= 1 (*)) "multiplication has one as its identity")
    (check (= 9223372036854775808 (+ 9223372036854775807 1)) "integer addition is exact")
    (check (= 3/2 (* 3 1/2)) "multiplying exact numbers preserves exactness")
    (check (= -5 (- 5)) "unary subtraction negates")
    (check (= 3 (- 10 5 2)) "subtraction folds from the left")
    (check (= 1/4 (/ 4)) "unary exact division gives a reciprocal")
    (check (= 0.5 (/ 4 2.0 4)) "mixed division gives a double")))

(def ^:test integer-division-test
  (fn* []
    (check (= -2 (quot -7 3)) "quot truncates toward zero")
    (check (= -1 (rem -7 3)) "rem has the dividend's sign")
    (check (= 2 (mod -7 3)) "mod has the divisor's sign")
    (check (= -2 (mod 7 -3)) "mod honors a negative divisor")))

(def ^:test arithmetic-error-test
  (fn* []
    (check (= [:arithmetic "division by zero"]
              (try (/ 1 0)
                   (catch :arithmetic failure [(ex-category failure) (ex-message failure)])))
           "exact division by zero reports the arithmetic error")
    (check (= [:type "/: argument 3: expected a number, got string"]
              (try (/ 1 0 "bad")
                   (catch :type failure [(ex-category failure) (ex-message failure)])))
           "argument kinds are checked before division")
    (check (= ##Inf (/ 1 0.0)) "double zero follows IEEE division")))

(def ^:test relations-test
  (fn* []
    (check (< 1/2 0.75 1) "increasing mathematical values satisfy <")
    (check (<= 1 1.0 2) "<= accepts equal mixed numbers")
    (check (> 3 2.0 1) "decreasing mathematical values satisfy >")
    (check (>= 3 2.0 2) ">= accepts equal mixed numbers")
    (check (== 1 1.0) "numeric equality ignores exactness")
    (check (= false (== 9007199254740993 9007199254740992.0))
           "numeric equality does not round the exact number")
    (check (= false (< 1 ##NaN)) "a comparison with NaN is false")))

(def ^:test number-conversion-test
  (fn* []
    (check (= 1.5 (double 3/2)) "double converts exact ratios")
    (check (= -3 (numerator -6/4)) "numerator uses the reduced ratio")
    (check (= 2 (denominator -6/4)) "denominator uses the reduced ratio")
    (check (= 1 (denominator 5)) "an integer has denominator one")
    (check (= -2 (floor -1.5)) "floor rounds toward negative infinity")))

(def ^:test non-finite-test
  (fn* []
    (check (nan? ##NaN) "nan? recognizes NaN")
    (check (= false (nan? ##Inf)) "infinity is not NaN")
    (check (infinite? ##-Inf) "infinite? recognizes negative infinity")
    (check (= false (infinite? 1/2)) "a ratio is finite")
    (check (= [:arithmetic "floor: not a finite number"]
              (try (floor ##Inf)
                   (catch :arithmetic failure [(ex-category failure) (ex-message failure)])))
           "floor refuses infinity")))

(def ^:test parse-number-test
  (fn* []
    (check (= 1/2 (parse-number "2/4")) "parse-number reduces a ratio")
    (check (= 100.0 (parse-number "1e2")) "parse-number supports decimal exponents")
    (check (= nil (parse-number " 1")) "parse-number refuses surrounding whitespace")
    (check (= nil (parse-number "01")) "parse-number refuses leading zeroes")
    (check (= nil (parse-number "##Inf")) "parse-number refuses symbolic values")))

; Strings and names

(def ^:test printing-test
  (fn* []
    (check (= "prefix:a[1 2]" (str "prefix" nil :a [1 2])) "str concatenates without separators")
    (check (= "\"text\" {:a 1 :b 2} #{1 2}" (pr-str "text" {:b 2 :a 1} #{2 1}))
           "pr-str quotes strings and prints maps and sets canonically")
    (check (= "" (str)) "str of no arguments is empty")
    (check (= "" (pr-str)) "pr-str of no arguments is empty")))

(def ^:test subs-test
  (fn* []
    (check (= "\u00e9z" (subs "a\u00e9z" 1)) "subs starts at a scalar index")
    (check (= "\u00e9" (subs "a\u00e9z" 1 2)) "subs excludes the end index")
    (check (= "" (subs "a" 1 1)) "subs permits an empty range")
    (check (= [:out-of-bounds "subs: range 2..1 is out of bounds for a string of 1 characters"]
              (try (subs "a" 2)
                   (catch :out-of-bounds failure [(ex-category failure) (ex-message failure)])))
           "subs reports the requested range and scalar length")))

(def ^:test index-of-test
  (fn* []
    (check (= 1 (index-of "\u00e9aba" "a")) "index-of returns a scalar offset")
    (check (= 3 (index-of "\u00e9aba" "a" 2)) "index-of honors its start offset")
    (check (= nil (index-of "abc" "z")) "index-of returns nil for no match")
    (check (= :out-of-bounds
              (try (index-of "abc" "a" 4)
                   (catch :out-of-bounds failure (ex-category failure))))
           "index-of checks bounds on its start offset")))

(def ^:test codepoints-test
  (fn* []
    (check (= [65 233] (codepoints "A\u00e9")) "codepoints yields scalar values")
    (check (= :vector (type (codepoints ""))) "codepoints yields a vector even when empty")
    (check (= "A\u00e9" (from-codepoints '(65 233))) "from-codepoints accepts a list")
    (check (= "" (from-codepoints nil)) "from-codepoints treats nil as empty")
    (check (= :type
              (try (from-codepoints [55296]) (catch :type failure (ex-category failure))))
           "a surrogate is not a Unicode scalar")))

(def ^:test symbol-and-keyword-test
  (fn* []
    (check (= 'sample/a (symbol "sample/a")) "symbol parses a qualified name")
    (check (= 'sample/a (symbol :sample/a)) "symbol converts a keyword")
    (check (= 'a (symbol nil "a")) "nil gives an unqualified symbol")
    (check (= :sample/a (keyword "sample" "a")) "keyword accepts separate namespace and name")
    (check (= :sample/a (keyword 'sample/a)) "keyword converts a symbol")
    (check (= :type (try (symbol "  a") (catch :type failure (ex-category failure))))
           "symbol refuses surrounding whitespace")))

(def ^:test name-and-namespace-test
  (fn* []
    (check (= "entry" (name :sample/entry)) "name of a keyword omits its namespace")
    (check (= "entry" (name 'sample/entry)) "name of a symbol omits its namespace")
    (check (= "sample/entry" (name "sample/entry")) "name leaves strings as written")
    (check (= "sample" (namespace 'sample/entry)) "namespace returns the qualifier")
    (check (= nil (namespace :entry)) "an unqualified name has no namespace")))

(def ^:test gensym-test
  (fn* []
    (let* [a (gensym) b (gensym "local") c (gensym "local")]
      (check (= :symbol (type a)) "gensym creates a symbol")
      (check (= "g#" (subs (name a) 0 2)) "gensym has the specified default base")
      (check (= "local#" (subs (name b) 0 6)) "gensym accepts a custom base")
      (check (= false (= b c)) "gensym calls with the same base are distinct"))))

; Collections and iteration

(def ^:test constructors-test
  (fn* []
    (check (= :list (type (list 1 2))) "list constructs a list")
    (check (= [1 2] (vector 1 2)) "vector preserves argument order")
    (check (= :vector (type (vector))) "vector constructs an empty vector with no arguments")
    (check (= #{1 2} (hash-set 2 1 2)) "hash-set collapses equal items")
    (check (= {:a 2} (hash-map :a 1 :a 2)) "hash-map uses the last value for equal keys")
    (check (= "hash-map: expected an even number of arguments, got 1"
              (try (hash-map :a) (catch :type failure (ex-message failure))))
           "hash-map refuses incomplete pairs")))

(def ^:test seq-test
  (fn* []
    (check (= '([:a 1] [:b 2]) (seq {:b 2 :a 1})) "seq iterates map entries canonically")
    (check (= '(1 2) (seq #{2 1})) "seq iterates sets canonically")
    (check (= :list (type (seq [1]))) "seq of a nonempty vector returns a list")
    (check (= :vector (type (first (seq {:a 1})))) "map entries are vectors")
    (check (= nil (seq [])) "seq of an empty vector is nil")
    (check (= nil (seq nil)) "seq of nil is nil")))

(def ^:test first-rest-cons-test
  (fn* []
    (check (= 1 (first [1 2])) "first works on a vector")
    (check (= nil (first nil)) "first of nil is nil")
    (check (= '(2 3) (rest #{3 1 2})) "rest omits the first canonical item of a set")
    (check (= :list (type (rest nil))) "rest of nil is an empty list")
    (check (= '(:head [:a 1] [:b 2]) (cons :head {:b 2 :a 1})) "cons prefixes a map's sequence")
    (check (= [:type "first: argument 1: expected a sequence, got string"]
              (try (first "abc")
                   (catch :type failure [(ex-category failure) (ex-message failure)])))
           "strings do not have a sequence view")))

(def ^:test count-test
  (fn* []
    (check (= 2 (count "A\u00e9")) "count counts string scalars")
    (check (= 2 (count {:a 1 :b 2})) "count counts map entries")
    (check (= 0 (count nil)) "count treats nil as empty")
    (check (= :type (try (count 3) (catch :type failure (ex-category failure))))
           "count rejects a number")))

(def ^:test nth-test
  (fn* []
    (check (= :b (nth '(:a :b) 1)) "nth accepts lists")
    (check (= :a (nth [:a] 0)) "nth accepts vectors")
    (check (= :missing (nth [:a] 100000000000000000000 :missing))
           "nth uses the fallback for an oversized index")
    (check (= "nth: index -1 is out of bounds for a vector of 1 items"
              (try (nth [:a] -1) (catch :out-of-bounds failure (ex-message failure))))
           "nth reports a negative index as out of bounds")))

(def ^:test get-and-contains?-test
  (fn* []
    (check (= nil (get {:a nil} :a :missing)) "get distinguishes a stored nil from absence")
    (check (contains? {:a nil} :a) "a key with value nil is present")
    (check (= false (get #{true false} false :missing)) "get returns a false set member")
    (check (= :b (get [:a :b] 1)) "get accepts a vector index")
    (check (= :missing (get [:a] 0.0 :missing)) "a double is not a vector index")
    (check (= false (contains? [:a] -1)) "a vector does not contain a negative index")
    (check (= :missing (get nil + :missing)) "get on nil does not check orderability")))

(def ^:test assoc-test
  (fn* []
    (check (= {:a 2 :b 3} (assoc {:a 1} :a 2 :b 3)) "assoc adds and replaces map entries")
    (check (= {:a 1} (assoc nil :a 1)) "assoc on nil creates a map")
    (check (= [:b :c] (assoc [:a] 0 :b 1 :c)) "assoc replaces or appends in a vector")
    (check (= "assoc: expected a value for each key"
              (try (assoc nil :a 1 :b) (catch :type failure (ex-message failure))))
           "assoc checks for incomplete pairs")))

(def ^:test dissoc-and-disj-test
  (fn* []
    (check (= {:b 2} (dissoc {:a 1 :b 2 :c 3} :a :missing :c)) "dissoc removes map entries")
    (check (= #{2} (disj #{1 2 3} 1 4 3)) "disj removes set items")
    (check (= nil (dissoc nil +)) "dissoc on nil does not check orderability")
    (check (= nil (disj nil +)) "disj on nil does not check orderability")
    (check (= :not-orderable
              (try (dissoc {} +) (catch :not-orderable failure (ex-category failure))))
           "dissoc checks orderability for a map")))

(def ^:test conj-test
  (fn* []
    (check (= '(3 2 1) (conj '(1) 2 3)) "conj prepends to lists, processing items left to right")
    (check (= [1 2 3] (conj [1] 2 3)) "conj appends to vectors")
    (check (= #{1 2} (conj #{1} 2 1)) "conj adds distinct set items")
    (check (= {:a 2 :b 3} (conj {:a 1} [:a 2] {:b 3})) "map conj accepts entries and maps")
    (check (= '(1) (conj nil 1)) "conj on nil builds a list")
    (check (= nil (conj nil)) "conj without new items leaves nil as nil")
    (check (= :type (try (conj {} nil) (catch :type failure (ex-category failure))))
           "nil cannot be conjoined into a map")))

(def ^:test keys-and-vals-test
  (fn* []
    (check (= '(:a :b) (keys {:b 2 :a 9})) "keys use canonical key order")
    (check (= '(9 2) (vals {:b 2 :a 9})) "vals follow the order of the keys")
    (check (= :list (type (keys {:a 1}))) "keys produces a list")
    (check (= nil (keys {})) "keys of an empty map is nil")
    (check (= nil (vals nil)) "vals of nil is nil")))

(def ^:test peek-and-pop-test
  (fn* []
    (check (= 1 (peek '(1 2))) "peek uses the front of a list")
    (check (= 2 (peek [1 2])) "peek uses the back of a vector")
    (check (= nil (peek [])) "peek of an empty vector is nil")
    (check (= '(2) (pop '(1 2))) "pop drops the front of a list")
    (check (= [1] (pop [1 2])) "pop drops the back of a vector")
    (check (= nil (pop nil)) "pop on nil returns nil")
    (check (= "pop: the list is empty"
              (try (pop '()) (catch :out-of-bounds failure (ex-message failure))))
           "pop reports an empty list as out of bounds")))

(def ^:test subvec-and-vec-test
  (fn* []
    (check (= [2 3] (subvec [1 2 3] 1)) "subvec defaults to the vector's length")
    (check (= [2] (subvec [1 2 3] 1 2)) "subvec excludes the end index")
    (check (= :vector (type (subvec [1] 1 1))) "an empty subvec is still a vector")
    (check (= [[:a 1] [:b 2]] (vec {:b 2 :a 1})) "vec accepts a map's sequence view")
    (check (= [] (vec nil)) "vec of nil gives an empty vector")
    (check (= :out-of-bounds
              (try (subvec [1] 1 0) (catch :out-of-bounds failure (ex-category failure))))
           "subvec rejects an inverted range")))

(def ^:test reduce-test
  (fn* []
    (check (= 4 (reduce - 10 [1 2 3])) "reduce with an initial value folds left to right")
    (check (= :initial (reduce + :initial nil)) "explicit initial value survives empty input")
    (check (= 5 (reduce - [10 3 2])) "reduce without an initial value starts at the first item")
    (check (= 7 (reduce - [7])) "a one-item reduce does not call the reducer")
    (check (= 0 (reduce + [])) "empty reduce without an initial value calls the zero-arity reducer")
    (check (= 1 (reduce * nil)) "nil is an empty input for two-argument reduce")
    (check (= [[:a 1] [:b 2]]
              (reduce (fn* [acc entry] (conj acc entry)) [] {:b 2 :a 1}))
           "reduce visits map entries in canonical order")))

(def ^:test sort-test
  (fn* []
    (check (= '(nil false 1 1.0 :a) (sort [:a 1.0 false 1 nil])) "sort uses canonical order")
    (check (= '(3 2 1) (sort > [1 3 2])) "sort supports a boolean comparator")
    (check (= '(3 2 1) (sort (fn* [a b] (compare b a)) [1 3 2]))
           "sort supports a numeric comparator")
    (check (= :list (type (sort nil))) "empty sort returns a list")
    (check (= :type
              (try (sort (fn* [a b] :bad) [1 2]) (catch :type failure (ex-category failure))))
           "sort rejects a nonnumeric, nonboolean comparator result")))

(def ^:test apply-test
  (fn* []
    (check (= 6 (apply + '(1 2 3))) "apply accepts a final list")
    (check (= 6 (apply + 1 [2 3])) "apply combines fixed arguments with the final sequence")
    (check (= [[:a 1] [:b 2]] (apply vector {:b 2 :a 1})) "apply spreads canonical map entries")
    (check (= 2 (apply + 2 nil)) "apply on nil supplies no additional arguments")
    (check (= :arity (try (apply quot [1]) (catch :arity failure (ex-category failure))))
           "apply checks the called function's arity")))

; Errors, metadata and special forms

(def ^:test error-construction-test
  (fn* []
    (let* [cause (ex-info "original" {:step 1})
           failure (error :example/failure "wrapped" nil cause)]
      (check (= "wrapped" (ex-message failure)) "error retains its message")
      (check (= :example/failure (ex-category failure)) "error retains its category")
      (check (= {} (ex-data failure)) "nil error data means an empty map")
      (check (= cause (ex-cause failure)) "error retains its cause")
      (check (= {:step 1} (ex-data cause)) "ex-info retains its data")
      (check (= :user (ex-category cause)) "ex-info uses the user category")
      (check (= nil (ex-location failure)) "unraised errors do not have a location")
      (check (= :vector (type (ex-trace failure))) "an error trace is a vector"))))

(def ^:test throw-and-catch-test
  (fn* []
    (let* [original (ex-info "example" {})
           caught (try (throw original) (catch :user failure failure))]
      (check (= "example" (ex-message caught)) "catch binds the raised error")
      (check (= false (= original caught)) "throw locates an unlocated error by copying it")
      (check (= :map (type (ex-location caught))) "a thrown error has a location map")
      (check (identical? caught (try (throw caught) (catch :default failure failure)))
             "throwing a located error preserves its identity"))
    (check (= [:type "throw expects an error, not a keyword"]
              (try (throw :wrong)
                   (catch :type failure [(ex-category failure) (ex-message failure)])))
           "throw rejects values that are not errors")))

(def ^:test metadata-test
  (fn* []
    (let* [original (with-meta [1] {:tag true})]
      (check (= {:tag true} (meta original)) "with-meta installs metadata")
      (check (= {:tag true} (meta (conj original 2))) "conj preserves collection metadata")
      (check (= nil (meta (with-meta original nil))) "with-meta removes metadata with nil")
      (check (= [1] original) "metadata is ignored by equality"))
    (check (= {} (meta (with-meta 'sample {}))) "empty metadata is distinct from absent metadata")
    (check (= nil (meta (fn* [] nil))) "functions have no metadata")))

(def ^:test macroexpand-test
  (fn* []
    (check (= '(+ 1 2) (macroexpand-1 '(+ 1 2))) "native calls do not expand as macros")
    (check (= '(ordinary-form 1) (macroexpand '(ordinary-form 1)))
           "macroexpand leaves a form with an unresolved head as data")
    (check (= [1 2] (macroexpand [1 2])) "macroexpand leaves a vector unchanged")))

(def ^:test lexical-bindings-test
  (fn* []
    (check (= 5 (let* [x 2 x (+ x 3)] x)) "a sequential binding can shadow an earlier one")
    (check (= :truthy (if [] :truthy :falsey)) "empty collections are truthy")
    (check (= nil (if false :untaken)) "if without an else returns nil for a false test")
    (check (= :last (do :first :last)) "do returns the value of its last form")
    (check (= 'unresolved (quote unresolved)) "quote returns an unresolved symbol as data")))

(def ^:test function-arities-test
  (fn* []
    (let* [f (fn* ([] :empty) ([x] x) ([x y & tail] [x y tail]))]
      (check (= :empty (f)) "a fixed arity may take no arguments")
      (check (= :one (f :one)) "the fixed arity receives its argument")
      (check (= '[1 2 (3 4)] (f 1 2 3 4)) "variadic arguments form a list")
      (check (= [1 2 nil] (f 1 2)) "the variadic rest is nil when empty"))
    (check (= 10 ((fn* sum [n] (if (= n 0) 0 (+ n (sum (- n 1))))) 4))
           "a named closure can call itself")))

(def ^:test loop-recur-test
  (fn* []
    (check (= 10 (loop* [n 4 acc 0]
                   (if (= n 0) acc (recur (- n 1) (+ acc n)))))
           "recur evaluates its arguments before rebinding the loop locals")
    (check (= '(1 2)
              ((fn* [n & tail]
                 (if (= n 0) tail (recur (- n 1) (cons n tail))))
               2))
           "recur rebinds a variadic rest as one argument")))
