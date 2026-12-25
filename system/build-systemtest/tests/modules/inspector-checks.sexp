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

(deftest inspector-index-entry [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (let [result (inspect e ["index-entry" "index-entry/valid.entry"])]
      (is (= 0 (get result :exit)) "valid index entry is accepted")
      (is (= (str "key 000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f\n"
                  "output app executable blob,258,b3:202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f\n"
                  "output bin plain tree,72623859790382856,b3:404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f\n"
                  "checksum a85eb46a1c782ed42983b571362cb2c34d074eecb851b92baaa1036ff086aefb\n")
             (get result :stdout))
          "valid index entry prints its key, two ordered outputs and checksum")
      (is (= "" (get result :stderr)) "valid index entry is silent on stderr"))
    (for [[name diagnostic]
          [["short-header.entry" "not an index entry"]
           ["wrong-header.entry" "not an index entry"]
           ["name-space.entry" "not an index entry"]
           ["name-line-feed.entry" "not an index entry"]
           ["bad-executable.entry" "not an index entry"]
           ["truncated-checksum.entry" "truncated index entry"]
           ["unused-bytes.entry" "unused bytes"]
           ["out-of-order.entry" "outputs out of order"]
           ["duplicate-name.entry" "outputs out of order"]
           ["bad-kind.entry" "invalid reference"]
           ["bad-algorithm.entry" "invalid reference"]
           ["invalid-utf8.entry" "not an index entry"]]]
      (let [path (str "index-entry/" name)
            result (inspect e ["index-entry" path])]
        (is (= 1 (get result :exit)) (str "index entry refusal status: " name))
        (is (= "" (get result :stdout)) (str "index entry refusal stdout: " name))
        (is (= (str "inspector: " path ": " diagnostic "\n") (get result :stderr))
            (str "index entry refusal diagnostic: " name))))))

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
