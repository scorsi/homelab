(ns build.inspector-checks
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(defn fixture [name]
  (str "checkout/system/build-testkit/tests/inspector/" name))

(defn inspect [e args]
  (t/run e (assoc t/plain-fields :arguments (into ["tools/inspector"] args)) operation-timeout-ms))

(def not-elf "not a 64-bit x86-64 ELF file")
(def truncated "truncated ELF structure")

(defn check-elf-refusal [environment name message]
  (let [path (fixture name)
        result (inspect environment ["elf" path])]
    (is (= 1 (get result :exit)) (str "elf refusal status: " name))
    (is (= "" (get result :stdout)) (str "elf refusal standard output: " name))
    (is (= (str "inspector: " path ": " message "\n") (get result :stderr))
        (str "elf refusal diagnostic: " name))))

(deftest inspector-same [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (for [[name expected] [["copy.bin" "same\n"]
                             ["different.bin" "differ at 3\n"]
                             ["shorter.bin" "differ at 3\n"]]]
      (let [result (t/succeeded (inspect e ["same" (fixture "original.bin") (fixture name)]))]
        (is (= expected (get result :stdout)) (str "same: " name))))))

(deftest inspector-elf [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (for [[name count interp rpath runpath symbols]
            [["stripped.elf" 1 "absent" "absent" "absent" "absent"]
             ["interpreter.elf" 1 "present" "absent" "absent" "absent"]
             ["rpath.elf" 1 "absent" "present" "absent" "absent"]
             ["runpath.elf" 1 "absent" "absent" "present" "absent"]
             ["symbols.elf" 1 "absent" "absent" "absent" "present"]
             ["symbols-with-data.elf" 1 "absent" "absent" "absent" "present"]
             ["load.elf" 0 "absent" "absent" "absent" "absent"]
             ["dynamic-padding.elf" 1 "absent" "absent" "absent" "absent"]
             ["needed-after-null.elf" 1 "absent" "absent" "absent" "absent"]
             ["no-needed.elf" 0 "absent" "absent" "absent" "absent"]]]
      (let [result (t/succeeded (inspect e ["elf" (fixture name)]))]
        (is (= (str "class ELF64 little-endian x86-64\n"
                    "dynamic-dependencies " count "\n"
                    "interpreter " interp "\n"
                    "rpath " rpath "\n"
                    "runpath " runpath "\n"
                    "symbol-table " symbols "\n")
               (get result :stdout))
            (str "elf: " name))))
    (for [[name message] [["invalid.elf" not-elf]
                         ["truncated.elf" truncated]
                         ["wrong-byte-order.elf" not-elf]
                         ["wrong-machine.elf" not-elf]
                         ["partial-dynamic-record.elf" truncated]]]
      (check-elf-refusal e name message))))

(deftest inspector-elf-version [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (check-elf-refusal e "zero-version.elf" not-elf)))

(deftest inspector-elf-section-offset [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (check-elf-refusal e "zero-section-offset.elf" not-elf)))

(deftest inspector-elf-load-range [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (check-elf-refusal e "load-out-of-range.elf" truncated)))

(deftest inspector-elf-symbol-range [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (check-elf-refusal e "symbols-out-of-range.elf" truncated)))

(deftest inspector-find [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (let [path (fixture "find.bin")
          absent (fixture "original.bin")
          result (t/succeeded (inspect e ["find" "END" "START" "CROSS" "--" path absent]))]
      ; The inspector reads the file whole. CROSS still straddles the 4 KiB
      ; boundary to cover this case if the implementation later reads in blocks.
      (is (= (str path ": END at 4099\n" path ": START at 0\n" path ": CROSS at 4094\n")
             (get result :stdout))
          "find reports file and needle order, including start, end and a 4 KiB boundary")
      (is (= "" (get (t/succeeded (inspect e ["find" "CROSS" "--" absent])) :stdout))
          "find prints nothing for an absent needle"))))
