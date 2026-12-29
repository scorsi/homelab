(ns test.core
  "What every test file uses: defscenario declares a scenario."
  {:export :public})

(defmacro defscenario
  "Declares the scenario name, whose value is the map fields. Every field is required: :asked,
  :backend, :environments, :grace-ms, :limits, :namespace, :runner, :runner-memory-bytes,
  :soft-deadline-ms and :tests. The name is defined as that value and marked :scenario; the test command checks the
  name and the fields once the test file is evaluated."
  [name fields]
  ; No form of the expansion may carry a location of this file, so that what def refuses is
  ; located at the call of defscenario: the list is built by list and the symbol by symbol, a
  ; quoted symbol keeping the place where it is written. A name that is not a symbol is replaced
  ; by nil, which def refuses at the call.
  (list (symbol "def")
        (when (symbol? name)
          (with-meta name (assoc (meta name) :scenario true)))
        fields))
