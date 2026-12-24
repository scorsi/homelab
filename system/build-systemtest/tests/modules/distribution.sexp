(ns build.distribution
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? split split-lines starts-with? triml]]
            [sexp-lang.test :refer [deftest is testing]]
            [test.scenario :as t]))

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

(defn initialized-libraries [messages]
  (let [init "calling init: "]
    (reduce (fn [paths message]
              (cond
                ; The launcher's /bin/sh image can use host libraries before exec, with
                ; the same PID. Its transfer record ends that image's loader startup.
                (= message "transferring control: /bin/sh") []
                (starts-with? message init)
                (let [path (subs message (count init))]
                  (if (contains? #{"libc.so.6" "libm.so.6"} (last (split path "/" -1)))
                    (conj paths path)
                    paths))
                :else paths))
            [] messages)))

(defn without-leading-dot-component [root path]
  ; The launcher can start the loader with ./ before its relative bundle path.
  (let [prefix (str root "/./")]
    (if (starts-with? path prefix)
      (str root "/" (subs path (count prefix)))
      path)))

(deftest distribution [moved incomplete]
  (testing "the moved bundle runs with its original arguments and bundled libraries"
    (t/with-environment [e moved {} operation-timeout-ms]
      (let [root (get (t/succeeded
                        (t/run e (assoc t/plain-fields :arguments ["/bin/sh" "-c" "printf '%s' \"$PWD\""])
                               operation-timeout-ms))
                      :stdout)
            result (t/succeeded
                     (t/run e (merge t/plain-fields
                                     {:arguments ["moved bundle :;/witness" "two words" ""]
                                      :environment {"LD_DEBUG" "libs"}})
                            operation-timeout-ms))
            records (keep loader-record (split-lines (get result :stderr)))
            witness-pids (keep (fn [[pid message]]
                                 (when (= message "transferring control: moved bundle :;/witness") pid))
                               records)]
        (is (= "argv0: moved bundle :;/witness\nargument 1: \"two words\"\nargument 2: \"\"\n"
               (get result :stdout)))
        (is (starts-with? root "/") "the environment root is absolute")
        (is (= 1 (count witness-pids)) "the loader transferred control to the witness")
        (let [messages (keep (fn [[pid message]]
                               (when (= pid (first witness-pids)) message))
                             records)
              paths (initialized-libraries messages)]
          (is (= #{(str root "/moved bundle :;/libc.so.6")
                   (str root "/moved bundle :;/libm.so.6")}
                 (into #{} (map (fn [path] (without-leading-dot-component root path)) paths))))))))
  (testing "the incomplete bundle refuses to start"
    (t/with-environment [e incomplete {} operation-timeout-ms]
      (let [result (t/run e (assoc t/plain-fields :arguments ["bundle/witness"]) operation-timeout-ms)]
        (is (= 1 (get result :exit)))
        (is (= "" (get result :stdout)))
        (is (= "bundle/witness: missing distribution file: libm.so.6\n" (get result :stderr)))))))
