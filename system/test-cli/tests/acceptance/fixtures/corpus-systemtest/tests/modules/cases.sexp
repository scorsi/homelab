(ns corpus.cases
  (:require [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(deftest passes [] :returned)

(deftest failing-assertion []
  (is (= 1 2)))

(deftest uncaught-error []
  (try
    (throw (ex-info "corpus inner" {:detail 17}))
    (catch :user inner
      (throw (ex-info "corpus outer" {:detail 23} inner)))))

(deftest exceeded-deadline [log]
  (try
    (loop* [] (recur))
    (finally (t/log log "soft cleanup"))))

(deftest outlasted-grace [clock log]
  (try
    (loop* [] (recur))
    (finally
      (t/log log "hard cleanup began")
      (t/sleep clock 86400000)
      (t/log log "hard cleanup returned"))))

(def gate-command
  (merge t/plain-fields
    {:arguments ["/bin/sh" "-c"
      (str "printf 'gate stdout\\n'; printf 'gate stderr\\n' >&2\n"
           "(while [ ! -p child-gate ]; do :; done; IFS= read -r resume < child-gate) &\n"
           ": > ready\n"
           "while [ ! -p release ]; do :; done\n"
           "IFS= read -r resume < release && [ \"$resume\" = resume ] || exit 38\n"
           "if [ -f paths ]; then\n"
           "  while IFS=' ' read -r kind path; do\n"
           "    case $kind in\n"
           "      file) [ -f \"$path\" ] && [ ! -s \"$path\" ] || exit 33 ;;\n"
           "      dir) [ -d \"$path\" ] || exit 34;\n"
           "           for entry in \"$path\"/* \"$path\"/.[!.]* \"$path\"/..?*; do\n"
           "             if [ -e \"$entry\" ] || [ -L \"$entry\" ]; then printf 'visible entry in %s\\n' \"$path\" >&2; exit 34; fi;\n"
           "           done\n"
           "           if ( : > \"$path/unexpected-write\" ) 2>/dev/null; then exit 35; fi ;;\n"
           "      missing-target) [ ! -e \"$path\" ] || exit 36 ;;\n"
           "      absent) [ ! -e \"$path\" ] && [ ! -L \"$path\" ] || { printf 'visible path %s\\n' \"$path\" >&2; exit 36; } ;;\n"
           "      *) exit 37 ;;\n"
           "    esac\n"
           "  done < paths\n"
           "fi\n"
           "printf 'released\\n'")]}))

(deftest wait-for-release [box]
  (let [e (t/start box {} 10000)
        r (t/run e gate-command 25000)]
    (is (= 0 (get r :exit)))))

(deftest exhaust-memory [box log]
  (let [e (t/start box {} 10000)]
    (is (= 0 (get (t/run e gate-command 25000) :exit)))
    (t/log log "allocating")
    (loop* [retained []]
      (recur (conj retained (vec (range 65536)))))))
