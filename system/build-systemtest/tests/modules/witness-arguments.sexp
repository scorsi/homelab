(ns build.witness-arguments
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [is]]
            [test.scenario :as t]))

(def cases
  [["no arguments" [] ""]
   ["empty argument" [""] "argument 1: \"\"\n"]
   ["spaces" ["two words"] "argument 1: \"two words\"\n"]
   ["line feed" ["line\nfeed"] "argument 1: \"line\\nfeed\"\n"]
   ["double quote" ["\""] "argument 1: \"\\\"\"\n"]
   ["high byte" ["@high-byte@"] "argument 1: \"\\128\"\n"]
   ["six arguments" ["" "two words" "line\nfeed" "\"" "@high-byte@" "last"]
    (str "argument 1: \"\"\n"
         "argument 2: \"two words\"\n"
         "argument 3: \"line\\nfeed\"\n"
         "argument 4: \"\\\"\"\n"
         "argument 5: \"\\128\"\n"
         "argument 6: \"last\"\n")]])

(def input "unread standard input\n")

(def invocation
  ["/bin/sh" "-ec"
   (str
     ; The language's strings are UTF-8. Create the single non-UTF-8 byte in sh.
     "for arg do\n"
     "  shift\n"
     "  if [ \"$arg\" = '@high-byte@' ]; then arg=$(printf '\\200'); fi\n"
     "  set -- \"$@\" \"$arg\"\n"
     "done\n"
     "\"$@\"\n"
     ; The launcher and this shell share the offset of the command's stdin.
     "while IFS= read -r line; do printf '%s\\n' \"$line\"; done > stdin.remaining\n")
   "sh"])

(defn check-arguments [environment form launcher]
  (for [[name arguments expected-lines] cases]
    (let [description (str form " " name)
          command (merge t/plain-fields
                         {:arguments (into (conj invocation launcher) arguments)
                          :environment {"LC_ALL" "C"}
                          :input input})
          result (t/run environment command operation-timeout-ms)]
      (is (= 0 (get result :exit)) (str description " exits with status 0"))
      (is (= (str "argv0: " launcher "\n" expected-lines) (get result :stdout))
          (str description " prints the exact argv"))
      (is (= "" (get result :stderr)) (str description " leaves stderr empty"))
      (is (= input (t/read-file environment "stdin.remaining" operation-timeout-ms))
          (str description " leaves stdin unread")))))
