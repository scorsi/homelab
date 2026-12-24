(ns test.scenario
  "What a scenario requires to reach its environments: the operations of the runner under their
  names, steps and helpers."
  {:export :public}
  (:require [sexp-lang.test :refer [testing]]
            [test.native :as native]))

; 1. The operations. Each name is the native itself, so that a call is checked as a call of the
; native and what it raises is located at the call.

(def ^{:doc "The environment started, with each directory of the map directories copied at its
  path."
       :arglists '([environment directories timeout])}
  start
  native/start)

(def ^{:doc "nil, once the started environment is ended." :arglists '([started timeout])}
  end
  native/end)

(def ^{:doc "The map of how the command ended in the started environment: :exit, :signal, :stdout,
  :stderr, :stdout-bytes, :stderr-bytes."
       :arglists '([started command timeout])}
  run
  native/run)

(def ^{:doc "The content of the file at path, as a string." :arglists '([started path timeout])}
  read-file
  native/read-file)

(def ^{:doc "The content of the file at path, in lowercase hexadecimal."
       :arglists '([started path timeout])}
  read-bytes
  native/read-bytes)

(def ^{:doc "The directory at path of the started environment, to pass to start."
       :arglists '([started path])}
  directory
  native/directory)

(def ^{:doc "nil, once message is written to the report." :arglists '([log message])}
  log
  native/log)

(def ^{:doc "The milliseconds since the run began, never beyond the soft deadline."
       :arglists '([clock])}
  now
  native/now)

(def ^{:doc "nil, after duration milliseconds." :arglists '([clock duration])}
  sleep
  native/sleep)

; 2. Steps and helpers. A list built by the kernel has no location of its own: the calls that
; these macros build so raise at the call of the macro, in the scenario.

(defmacro step
  "The value of body, run as the step name of the report."
  [log name & body]
  (let [the-log (gensym "log")
        the-name (gensym "name")
        value (gensym "value")
        e (gensym "e")]
    `(let* [~the-log ~log
            ~the-name ~name]
       ~(list `native/begin-step the-log the-name)
       (let* [~value (try
                       ~(cons `testing (cons the-name body))
                       (catch :default ~e
                         ~(list `native/end-step the-log the-name :raised)
                         (throw ~e)))]
         ~(list `native/end-step the-log the-name :returned)
         ~value))))

(defmacro with-environment
  "The value of body, with name bound to the environment started, which is ended afterwards."
  {:arglists '([[name environment directories timeout] & body])}
  [bindings & body]
  (when-not (and (vector? bindings)
                 (= 4 (count bindings))
                 (symbol? (first bindings))
                 (nil? (namespace (first bindings))))
    (throw (error :syntax
                  "with-environment: expected [name environment directories timeout]"
                  {:form bindings})))
  (let [[name environment directories timeout] bindings
        the-environment (gensym "environment")
        the-directories (gensym "directories")
        the-timeout (gensym "timeout")
        started (gensym "started")]
    `(let* [~the-environment ~environment
            ~the-directories ~directories
            ~the-timeout ~timeout
            ~started ~(list `native/start the-environment the-directories the-timeout)]
       (try
         (let* [~name ~started]
           ~@body)
         (finally
           ~(list `native/end started the-timeout))))))

(def ^{:doc "The fields of a command that has no variable, runs at the root and reads nothing:
  :directory, :environment, :input."}
  plain-fields
  {:directory "." :environment {} :input nil})

; A macro, so that the error is located at its call.
(defmacro succeeded
  "result when its command exited with status 0, else a :test/failure error."
  [result]
  (let [value (gensym "result")
        failure `(error :test/failure
                        (str (if (nil? (get ~value :exit))
                               (str "the command was killed by signal " (get ~value :signal))
                               (str "the command exited with status " (get ~value :exit)))
                             (let* [text# (get ~value :stderr)]
                               (if (and (string? text#) (not (= "" text#)))
                                 (str ", standard error: "
                                      (subs text# (max 0 (- (count text#) 2000))))
                                 "")))
                        {:result ~value})]
    `(let* [~value ~result]
       (if (= 0 (get ~value :exit))
         ~value
         ~(list 'throw failure)))))
