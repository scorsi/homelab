(ns test.core
  "What every test file uses: defscenario declares a scenario."
  {:export :public})

; Whether form is a symbol without namespace that is a name: a lowercase letter, then lowercase
; letters, digits and -, 64 characters at most.
(defn- scenario-name? [form]
  (and (symbol? form)
       (nil? (namespace form))
       (let [characters (codepoints (name form))
             letter? (fn [c] (<= 97 c 122))
             digit? (fn [c] (<= 48 c 57))]
         (and (<= (count characters) 64)
              (letter? (first characters))
              (every? (fn [c] (or (letter? c) (digit? c) (= c 45))) characters)))))

(defmacro defscenario
  "Declares the scenario name, whose value is the map fields. Every field is required: :backend,
  :environments, :grace-ms, :limits, :namespace, :runner, :runner-memory-bytes, :soft-deadline-ms
  and :tests. The name is defined as that value and marked :scenario; the test command checks the
  fields once the test file is evaluated."
  {:arglists '([name fields])}
  [& parts]
  ; No form of the expansion may carry a location of this file, so that an error is located at
  ; the call of defscenario: the lists are built by list and the symbols by symbol, a quoted
  ; symbol keeping the place where it is written.
  (let [[scenario fields] parts]
    (if (and (= 2 (count parts)) (scenario-name? scenario))
      (list (symbol "def")
            (with-meta scenario (assoc (meta scenario) :scenario true))
            fields)
      (list (symbol "throw")
            (list (symbol "sexp-lang.kernel" "error")
                  :syntax
                  "defscenario: expected (defscenario name fields)"
                  {:form (list (symbol "quote") (cons (symbol "defscenario") parts))})))))
