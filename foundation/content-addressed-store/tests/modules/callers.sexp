(ns content-addressed-store.callers
  (:require [content-addressed-store.cases :refer [operation-timeout-ms printed relative start-case
                                                  verify]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

; Bound a hung executable while leaving time for setup and independent store verification.
(def ^:private replay-timeout-ms 180000)

(defn- replay [e c placed]
  (let [result (t/succeeded
                 (t/run e (assoc t/plain-fields
                                 :directory (relative c (get c :dir))
                                 :arguments [(str (get c :root) "/" placed "/test")])
                        replay-timeout-ms))]
    (is (= (t/read-file e (str placed "/stdout") operation-timeout-ms) (printed result :stdout))
        "standard output is what the engine recorded for the same executable")
    (is (= (t/read-file e (str placed "/stderr") operation-timeout-ms) (printed result :stderr))
        "standard error is what the engine recorded for the same executable")))

(deftest c-caller [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (let [c (start-case e "c-caller")]
      (step log "replay caller/test"
        (replay e c "caller"))
      (step log "verify the C caller's store"
        (let [result (verify e (assoc c :store (str (get c :dir) "/c-store")) "check")]
          (is (= 0 (get result :exit))
              (str "the store that a C caller made through the ABI is one that the store's own tool accepts: "
                   (get result :stderr))))))))

(deftest ocaml-binding [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (step log "replay binding/test"
      (replay e (start-case e "ocaml-binding") "binding"))))
