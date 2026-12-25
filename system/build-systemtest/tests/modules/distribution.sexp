(ns build.distribution
  (:require [build.bundle-listing :refer [expected-listing listing-script]]
            [build.distribution-builds :refer [check-builds]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [build.witness-arguments :refer [check-arguments]]
            [sexp-lang.string :refer [ends-with? replace split split-lines starts-with? triml]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(def moved-command
  (merge t/plain-fields
         {:arguments ["moved bundle :;/witness" "two words" ""]
          :environment {"LD_DEBUG" "libs"}}))

(def incomplete-command
  (assoc t/plain-fields :arguments ["bundle/witness"]))

(def bundle-listing-command
  (merge t/plain-fields
         {:directory "moved bundle :;"
          :environment {"LC_ALL" "C"}
          :arguments ["/bin/sh" "-ec" listing-script "sh" "."]}))

(defn loader-record [line]
  ; glibc writes a decimal PID, right-aligned in ten columns, then a colon and a tab.
  (let [[prefix message] (split line "\t" 2)]
    (when (and message (ends-with? prefix ":"))
      (let [pid (triml (subs prefix 0 (- (count prefix) 1)))
            padding (apply str (repeat (max 0 (- 10 (count pid))) " "))]
        (when (and (not= "" pid)
                   (not (starts-with? pid "0"))
                   (every? (fn [digit] (contains? #{"0" "1" "2" "3" "4" "5" "6" "7" "8" "9"} digit))
                           (split pid ""))
                   (= prefix (str padding pid ":")))
          [pid message])))))

(defn initialized-path [message]
  (let [prefix "calling init: "]
    (when (starts-with? message prefix)
      (subs message (count prefix)))))

(defn initialized-libraries [messages]
  (reduce (fn [paths message]
            ; The launcher's /bin/sh image can use host libraries before exec, with
            ; the same PID. Its transfer record ends that image's loader startup.
            (if (= message "transferring control: /bin/sh")
              []
              (if-let [path (initialized-path message)] (conj paths path) paths)))
          [] messages))

(defn without-leading-dot-component [root path]
  ; The launcher can start the loader with ./ before its relative bundle path.
  (let [prefix (str root "/./")]
    (if (starts-with? path prefix)
      (str root "/" (subs path (count prefix)))
      path)))

(defn library-paths [root paths library]
  (into []
        (keep (fn [path]
                (when (= library (last (split path "/" -1)))
                  (without-leading-dot-component root path)))
              paths)))

(defn bundled-once? [root witness-paths all-paths library]
  (let [expected (str root "/moved bundle :;/" library)]
    (and (= [expected] (library-paths root witness-paths library))
         (= 1 (count (filter (fn [path] (= expected (without-leading-dot-component root path)))
                             all-paths))))))

(defn check-loader [root launcher stderr]
  (let [records (keep loader-record (split-lines (or stderr "")))
        transfer (str "transferring control: " launcher)
        witness-pids (keep (fn [[pid message]] (when (= transfer message) pid)) records)]
    (is (= 1 (count witness-pids)) "the loader transferred control to the witness")
    (let [messages (keep (fn [[pid message]] (when (= pid (first witness-pids)) message)) records)
          paths (initialized-libraries messages)
          all-paths (keep (fn [[_ message]] (initialized-path message)) records)]
      (is (bundled-once? root paths all-paths "libc.so.6")
          "libc.so.6 is initialized only from the moved bundle")
      (is (bundled-once? root paths all-paths "libm.so.6")
          "libm.so.6 is initialized only from the moved bundle"))))

(def relative-launcher "moved bundle :;/witness")

(defn environment-root [environment]
  (get (t/succeeded
         (t/run environment
                (assoc t/plain-fields :arguments ["/bin/sh" "-c" "printf '%s' \"$PWD\""])
                operation-timeout-ms))
       :stdout))

(deftest distribution [moved incomplete]
  (t/with-environment [e moved {} operation-timeout-ms]
    (let [listing (t/succeeded (t/run e bundle-listing-command operation-timeout-ms))]
      (is (= expected-listing (get listing :stdout))
          "the moved bundle has exactly the five files with their expected executable flags"))
    (let [root (environment-root e)
          result (t/run e moved-command operation-timeout-ms)]
      (is (= 0 (get result :exit)) "the moved witness exits with status 0")
      (is (= "argv0: moved bundle :;/witness\nargument 1: \"two words\"\nargument 2: \"\"\n"
             (get result :stdout))
          "the moved witness prints its original path and arguments")
      (is (starts-with? root "/") "the environment root is absolute")
      (check-loader root relative-launcher (get result :stderr))))
  (t/with-environment [e incomplete {} operation-timeout-ms]
    (let [result (t/run e incomplete-command operation-timeout-ms)]
      (is (= 1 (get result :exit)) "the incomplete launcher exits with status 1")
      (is (= "" (get result :stdout)) "the incomplete launcher writes no standard output")
      (is (= "bundle/witness: missing distribution file: libm.so.6\n" (get result :stderr))
          "the incomplete launcher names the missing library"))))

(deftest witness-starts [moved]
  (t/with-environment [e moved {} operation-timeout-ms]
    (let [line (first (split-lines (t/read-file e relative-launcher operation-timeout-ms)))]
      (is (and (string? line) (starts-with? line "#!")
               (= "/bin/sh" (first (split (replace (triml (subs line 2)) "\t" " ") " "))))
          "the witness launcher names /bin/sh in its first line"))
    (let [root (environment-root e)
          absolute (str root "/" relative-launcher)]
      (is (starts-with? root "/") "the witness start probe gives an absolute environment root")
      (check-arguments e "absolute" absolute)
      (check-arguments e "relative" relative-launcher)
      (let [command (merge t/plain-fields {:arguments [absolute "two words" ""]
                                            :environment {"LD_DEBUG" "libs"}})
            debug (t/run e command operation-timeout-ms)]
        (is (= 0 (get debug :exit)) "the absolute witness with loader diagnostics exits with status 0")
        (is (= (str "argv0: " absolute "\nargument 1: \"two words\"\nargument 2: \"\"\n")
               (get debug :stdout))
            "the absolute witness with loader diagnostics prints the exact argv")
        (check-loader root absolute (get debug :stderr))))))

(deftest distribution-builds [builds log]
  (check-builds builds log))
