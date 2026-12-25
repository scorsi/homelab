(ns build.distribution
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? split split-lines starts-with? triml]]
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
          :arguments
          ["/bin/sh" "-ec"
           (str "list_entry() {\n"
                "  if [ -L \"$1\" ]; then kind=link;\n"
                "  elif [ -f \"$1\" ]; then kind=file;\n"
                "  elif [ -e \"$1\" ]; then kind=other;\n"
                "  else return 0; fi\n"
                "  if [ -x \"$1\" ]; then flag=executable; else flag=plain; fi\n"
                "  printf '%s %s %s\\n' \"$1\" \"$kind\" \"$flag\"\n"
                "}\n"
                ; Each glob is sorted in C locale. Dot entries fall between these two
                ; groups of visible names, which can include punctuation before a dot.
                "for entry in *; do if [ \"$entry\" \\< . ]; then list_entry \"$entry\"; fi; done\n"
                "for entry in .*; do case \"$entry\" in .|..) ;; *) list_entry \"$entry\" ;; esac; done\n"
                "for entry in *; do if [ \"$entry\" \\> . ]; then list_entry \"$entry\"; fi; done")]}))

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

(defn library-paths [root paths library]
  (into #{}
        (keep (fn [path]
                (when (= library (last (split path "/" -1)))
                  (without-leading-dot-component root path)))
              paths)))

(deftest distribution [moved incomplete]
  (t/with-environment [e moved {} operation-timeout-ms]
    (let [listing (t/succeeded (t/run e bundle-listing-command operation-timeout-ms))]
      (is (= (str "ld-linux-x86-64.so.2 file executable\n"
                  "libc.so.6 file plain\n"
                  "libm.so.6 file plain\n"
                  "witness file executable\n"
                  "witness-real file plain\n")
             (get listing :stdout))
          "the moved bundle has exactly the five files with their expected executable flags"))
    (let [root (get (t/succeeded
                      (t/run e (assoc t/plain-fields :arguments ["/bin/sh" "-c" "printf '%s' \"$PWD\""])
                             operation-timeout-ms))
                    :stdout)
          result (t/run e moved-command operation-timeout-ms)]
      (is (= 0 (get result :exit)) "the moved witness exits with status 0")
      (is (= "argv0: moved bundle :;/witness\nargument 1: \"two words\"\nargument 2: \"\"\n"
             (get result :stdout))
          "the moved witness prints its original path and arguments")
      (is (starts-with? root "/") "the environment root is absolute")
      (let [records (keep loader-record (split-lines (or (get result :stderr) "")))
            witness-pids (keep (fn [[pid message]]
                                 (when (= message "transferring control: moved bundle :;/witness") pid))
                               records)]
        (is (= 1 (count witness-pids)) "the loader transferred control to the witness")
        (let [messages (keep (fn [[pid message]]
                               (when (= pid (first witness-pids)) message))
                             records)
              paths (initialized-libraries messages)]
          (is (= #{(str root "/moved bundle :;/libc.so.6")}
                 (library-paths root paths "libc.so.6"))
              "libc.so.6 is initialized only from the moved bundle")
          (is (= #{(str root "/moved bundle :;/libm.so.6")}
                 (library-paths root paths "libm.so.6"))
              "libm.so.6 is initialized only from the moved bundle")))))
  (t/with-environment [e incomplete {} operation-timeout-ms]
    (let [result (t/run e incomplete-command operation-timeout-ms)]
      (is (= 1 (get result :exit)) "the incomplete launcher exits with status 1")
      (is (= "" (get result :stdout)) "the incomplete launcher writes no standard output")
      (is (= "bundle/witness: missing distribution file: libm.so.6\n" (get result :stderr))
          "the incomplete launcher names the missing library"))))
