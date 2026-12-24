(ns test.scenario-test
  (:require [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step with-environment]]))

(deftest bindings [clock box log]
  (is (= {:directory "." :environment {} :input nil} t/plain-fields))
  (let [first (t/start box {} 1000)
        second (t/start box {"copy" (t/directory first ".")} 1000)
        before (t/now clock)]
    (is (= "original" (t/read-file second "copy/sample" 1000)))
    (is (= "00ff" (t/read-bytes first "binary" 1000)))
    (is (= {:exit 0 :signal nil :stderr "" :stderr-bytes 0 :stdout "ok" :stdout-bytes 2}
           (t/succeeded
             (t/run second (merge t/plain-fields {:arguments ["reply"]}) 1000))))
    (is (= nil (t/log log "bindings")))
    (is (= nil (t/sleep clock 25)))
    (is (< before (t/now clock)))
    (is (= nil (t/end first 1000)))
    (is (= nil (t/end second 1000)))))

(deftest steps [log]
  (is (= 42 (step log (do (t/log log "name") "zeta") 42)))
  (step log "alpha"
    (try
      (step log "inner"
        (throw (ex-info "original" {:detail 42})))
      (catch :user e
        (is (= "original" (ex-message e)))
        (is (= {:detail 42} (ex-data e)))))))

(deftest step-assertion [log]
  (step log "outer"
    (step log "inner" (is false))))

(deftest environment-return [box log]
  (let [answer
        (with-environment [e box {} (do (t/log log "timeout") 1000)]
          (t/log log "body")
          (t/read-file e "sample" 1000))]
    (is (= "original" answer))
    (t/log log "after")))

(deftest environment-raise [box log]
  (try
    (with-environment [e box {} 1000]
      (is (= "original" (t/read-file e "sample" 1000)))
      (throw (ex-info "body raised" {})))
    (catch :user e
      (is (= "body raised" (ex-message e)))
      (t/log log "caught"))))

(deftest environment-end-raises [box]
  (with-environment [e box {} 1000]
    (throw (ex-info "replaced" {}))))

(deftest deadline-sleep [box clock log]
  (with-environment [e box {} 1000]
    (try
      (step log "waiting" (t/sleep clock 86400000))
      (finally
        (t/log log "inner finally")
        (is (= 1500 (t/now clock)))
        (is (= "original" (t/read-file e "sample" 1000)))
        (is (= 0 (:exit (t/run e (merge t/plain-fields {:arguments ["reply"]}) 1000))))))
    (t/log log "unreachable")))

(deftest deadline-run [box clock log]
  (with-environment [e box {} 1000]
    (try
      (t/run e (merge t/plain-fields {:arguments ["wait"]}) 86400000)
      (finally
        (is (= 1500 (t/now clock)))
        (t/log log "run finally")))))

(deftest deadline-start [box log]
  (try
    (t/start box {} 86400000)
    (finally (t/log log "start finally"))))

(deftest deadline-compute [log]
  (try
    (loop* [] (recur))
    (finally (t/log log "compute finally"))))

(deftest deadline-hard [clock log]
  (try
    (t/sleep clock 86400000)
    (finally
      (t/log log "hard finally")
      (t/sleep clock 86400000)
      (t/log log "unreachable"))))

(deftest succeeded-status []
  (t/succeeded {:exit 12 :signal nil :stderr ""}))

(deftest succeeded-signal []
  (t/succeeded {:exit nil :signal 9 :stderr nil}))

(deftest succeeded-stderr []
  (t/succeeded {:exit 3 :signal nil :stderr "because"}))

(deftest succeeded-tail []
  (t/succeeded {:exit 3 :signal nil :stderr (str "discard" (apply str (repeat 2000 "é")))}))
