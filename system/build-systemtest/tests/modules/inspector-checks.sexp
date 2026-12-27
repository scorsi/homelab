(ns build.inspector-checks
  (:require [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? includes? split-lines starts-with?]]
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

(defn check-inspector-output [environment verb name expected]
  (let [path (str verb "/" name)
        result (inspect environment [verb path])]
    (is (= 0 (get result :exit)) (str path ": accepted"))
    (is (= expected (get result :stdout)) (str path ": stdout"))
    (is (= "" (get result :stderr)) (str path ": stderr"))))

(defn check-inspector-refusal [environment verb name diagnostic]
  (let [path (str verb "/" name)
        result (inspect environment [verb path])]
    (is (= 1 (get result :exit)) (str path ": refused"))
    (is (= "" (get result :stdout)) (str path ": no partial stdout"))
    (is (= (str "inspector: " path diagnostic "\n") (get result :stderr))
        (str path ": refusal diagnostic"))))

(deftest inspector-data [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (check-inspector-output e "data" "values.sexp"
      (str "1\t:a/[0]\t1\n"
           "1\t:a/[1]\t-2\n"
           "1\t:a/[2]/:b\t:yes\n"
           "1\t:b/(0)\t\"x\\\\y\\\"z\"\n"
           "1\t:b/(1)\tsymbol\n"
           "1\t:c\t[]\n"
           "1\t:d\t()\n"
           "1\t:e\t{}\n"
           "2\t:a\t7\n"
           "2\t:b\t\"é\tz\"\n"))
    (check-inspector-output e "data" "empty.sexp" "")
    (check-inspector-output e "data" "empty-map.sexp" "1\t\t{}\n")
    (for [[name diagnostic]
          [["not-a-map.sexp" ":1: not a map"]
           ["nested-order.sexp" ":1: keys out of order"]
           ["duplicate-key.sexp" ":1: keys out of order"]
           ["non-keyword.sexp" ":1: keys out of order"]
           ["no-final-lf.sexp" ":2: no line feed at the end"]
           ["first-bad-line.sexp" ":2: not a map"]]]
      (check-inspector-refusal e "data" name diagnostic))
    (for [name ["odd-map.sexp" "open-bracket.sexp" "open-string.sexp"
                "trailing-form.sexp" "dispatch.sexp" "quote.sexp" "metadata.sexp"
                "deref.sexp" "unquote.sexp" "backslash.sexp" "comment.sexp"
                "invalid-utf8.sexp"]]
      (check-inspector-refusal e "data" name ":1: unreadable form"))))

(deftest inspector-definitions [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (check-inspector-output e "definitions" "module.sexp"
      (str "value\t3\t6\n"
           "public-false\t6\t25\n"
           "public-nested\t7\t32\n"
           "public-macro\t12\t18\n"
           "multi-line\t14\t3\n"))
    (check-inspector-output e "definitions" "unmatched-bracket.sexp" "before-bracket\t2\t6\n")
    (check-inspector-output e "definitions" "unclosed-string.sexp" "before-string\t2\t6\n")
    (check-inspector-refusal e "definitions" "missing.sexp" ": No such file or directory")))

(def valid-action-lines
  (str "toolchain \"witness\"\n"
       "toolchain-identity 000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f\n"
       "runner blob,258,b3:202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f\n"
       "platform \"linux\"\n"
       "policy local scratch-root \"/scratch\"\n"
       "steps 1\n"
       "step 0 program launcher\n"
       "step 0 cwd \".\"\n"
       "step 0 stdin null\n"
       "step 0 stdout \"stdout\"\n"
       "step 0 stderr \"stderr\"\n"
       "step 0 argv 2\n"
       "step 0 arg 0 atoms 3\n"
       "step 0 arg 0 atom output \"app\"\n"
       "step 0 arg 0 atom mount \"in/a\"\n"
       "step 0 arg 0 atom literal \"A\\\"\\\\\\x0a\\xab\"\n"
       "step 0 arg 1 atoms 0\n"
       "environment 2\n"
       "variable \"A\" \"v\"\n"
       "variable \"Z\" \"\"\n"
       "inputs 2\n"
       "inputs file \"in/a\" executable 0 ref blob,1,b3:0000000000000000000000000000000000000000000000000000000000000000\n"
       "inputs file \"in/b\" executable 1 ref blob,2,b3:1111111111111111111111111111111111111111111111111111111111111111\n"
       "consumed 2\n"
       "consumed file \"dep/a\" executable 0 ref blob,3,b3:2222222222222222222222222222222222222222222222222222222222222222\n"
       "consumed file \"dep/b\" executable 1 ref blob,4,b3:3333333333333333333333333333333333333333333333333333333333333333\n"
       "outputs 4\n"
       "output \"app\" kind executable role \"bin\" abi \"x\" executable 1 source file \"out/app\"\n"
       "output \"archive\" kind static-archive role \"lib\" abi absent executable 0 source file \"out/archive\"\n"
       "output \"err\" kind log role \"stderr\" abi absent executable 0 source stderr 0\n"
       "output \"log\" kind opaque \"cc\" \"txt\" role \"stdout\" abi absent executable 0 source stdout 0\n"))

(deftest inspector-action [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (check-inspector-output e "action" "valid.action" valid-action-lines)
    (for [[name reason]
          [["short-header" "truncated action header"]
           ["wrong-version" "expected Action v2 header"]
           ["truncated-toolchain" "truncated toolchain"]
           ["trailing" "trailing bytes"]
           ["unknown-atom" "unknown argument atom tag"]
           ["empty-steps" "empty step list"]
           ["environment-order" "environment not strictly sorted by name"]
           ["environment-duplicate" "environment not strictly sorted by name"]
           ["inputs-order" "inputs not strictly sorted by path"]
           ["consumed-order" "consumed not strictly sorted by path"]
           ["bad-executable" "unknown executable flag"]
           ["relative-scratch-root" "invalid scratch root path"]
           ["path-collision" "path collision at \"in/a\""]
           ["file-output-path-collision" "path collision at \"out/app\""]
           ["duplicate-output-path" "duplicate output path \"stderr\""]
           ["output-step-range" "output step index out of range"]
           ["non-executable-program" "program does not name an executable mount"]
           ["produced-is-mount" "produced program names a mount"]
           ["no-earlier-step" "no earlier step for \"in/c\""]
           ["trailing-before-cross-check" "trailing bytes"]
           ["undeclared-mount" "argument names an undeclared mount \"in/c\""]]]
      (check-inspector-refusal e "action" (str name ".action") (str ": " reason)))
    ; Only the common diagnostic prefix is specified for these two paths.
    (for [name ["parent-cwd.action" "nul-path.action"]]
      (let [path (str "action/" name)
            result (inspect e ["action" path])]
        (is (= 1 (get result :exit)) (str path ": refused"))
        (is (= "" (get result :stdout)) (str path ": no partial stdout"))
        (is (starts-with? (get result :stderr) (str "inspector: " path ": "))
            (str path ": refusal prefix"))))))

(deftest inspector-reencode-action [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (let [source "action/valid.action"
          encoded "encoded.action"
          original (t/read-bytes e source operation-timeout-ms)
          result (inspect e ["reencode-action" source encoded])]
      (is (= 0 (get result :exit)) "reencode-action accepts a valid action")
      (is (= "" (get result :stdout)) "reencode-action stdout")
      (is (= "" (get result :stderr)) "reencode-action stderr")
      (is (= original (t/read-bytes e encoded operation-timeout-ms))
          "reencode-action writes the exact fixture bytes"))
    ; Use an existing fixture of different bytes so overwriting it is observable.
    (let [destination "action/short-header.action"
          sentinel (t/read-bytes e destination operation-timeout-ms)
          result (inspect e ["reencode-action" "action/valid.action" destination])]
      (is (= 1 (get result :exit)) "reencode-action refuses an existing destination")
      (is (= "" (get result :stdout)) "existing destination: no stdout")
      (is (= sentinel (t/read-bytes e destination operation-timeout-ms))
          "reencode-action leaves the existing destination untouched"))
    (let [path "action/wrong-version.action"
          destination "rejected.action"
          result (inspect e ["reencode-action" path destination])]
      (is (= 1 (get result :exit)) "reencode-action refuses invalid input")
      (is (= "" (get result :stdout)) "invalid input: no stdout")
      (is (= (str "inspector: " path ": expected Action v2 header\n") (get result :stderr))
          "invalid input is diagnosed before writing")
      (is (thrown? :test/no-file (t/read-bytes e destination operation-timeout-ms))
          "invalid input leaves no destination"))
    (let [destination "incomplete.action"
          trace "failed-write.trace"
          rule "0:write:1:error=ENOSPC"
          result (t/run e
                        (assoc t/plain-fields :arguments
                               ["tracer/tracer" "--output" trace "--calls" "openat,write"
                                "--writing-opens"
                                "--rule" rule "--" "tools/inspector" "reencode-action"
                                "action/valid.action" destination])
                        operation-timeout-ms)
          recorded (t/read-file e trace operation-timeout-ms)]
      (is (includes? recorded (str " \"" destination "\" "))
          "reencode-action opened the destination for writing")
      (is (some (fn [line] (and (starts-with? line "rule 0 ")
                               (ends-with? line (str " " rule))))
                (split-lines recorded))
          "the tracer failed the first write")
      (is (= 1 (get result :exit)) "reencode-action refuses a failed write")
      (is (= "" (get result :stdout)) "failed write: no stdout")
      (is (thrown? :test/no-file (t/read-bytes e destination operation-timeout-ms))
          "reencode-action removes the incomplete destination"))))

(deftest inspector-vectors [probe]
  (t/with-environment [e probe {} operation-timeout-ms]
    (let [fixtures "checkout/system/build-engine/tests/vectors"]
      (let [result (t/run e
                          (assoc t/plain-fields :directory "store-tool" :arguments
                                 ["../tools/inspector" "vectors" "cas-test-tool" (str "../" fixtures)])
                          operation-timeout-ms)]
        (is (= 0 (get result :exit)) "vectors finds a bare tool name in its working directory")
        (is (= (t/read-file e (str fixtures "/expected.tsv") operation-timeout-ms)
               (get result :stdout))
            "vectors prints only the known-answer table")
        (is (= "" (get result :stderr)) "successful vectors: no stderr"))
      ; The fixture tool exits successfully without returning a hash.
      (let [tool (str fixtures "/workspace/foundation/vectors/tool.sh")
            result (inspect e ["vectors" tool fixtures])]
        (is (= 1 (get result :exit)) "vectors refuses a missing hash")
        (is (= "" (get result :stdout)) "vectors prints no table on a failed hash")
        (is (= (str "inspector: " tool ": hash-blob failed\n") (get result :stderr))
            "vectors diagnoses the hash tool")))))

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
