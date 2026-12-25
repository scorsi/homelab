(ns build.distribution-builds
  (:require [build.bundle-listing :refer [expected-listing listing-script]]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? includes? join split split-lines starts-with?]]
            [sexp-lang.test :refer [is]]
            [test.scenario :as t :refer [step]]))

; A cold build may start the pinned compiler and linker. Leave more time than
; the ordinary file operations, while the enclosing run still bounds all steps.
(def build-timeout-ms 40000)

(def store-command
  ["/bin/sh" "-ec"
   (str "for store do \"$PWD/installed/hlab-build\" store-create --store \"$PWD/$store\" "
        "--layout-version 1 --algorithm b3 --encoding none; done")
   "sh" "store-1" "store-2"])

(def build-script
  (str "\"$PWD/installed/hlab-build\" build --config \"$PWD/config\" "
       "--workspace \"$PWD/ws-$1\" --store \"$PWD/store-$1\" --index \"$PWD/index-$1\" "
       "--scratch \"$PWD/scratch-$1\" --trace \"$PWD/traces/$2\" --out \"$PWD/$2.out\" \"$3\""))

(def distribution-field-fixture "ws-1/system/distribution-field/build.sexp")

(def write-fixture-command
  ["/bin/sh" "-ec" "printf '%s' \"$1\" > \"$2\"" "sh"])

(def missing-command
  ["/bin/sh" "-ec" build-script "sh" "1" "missing" "distribution-field:program"])

(def cold-1-command
  ["/bin/sh" "-ec" build-script "sh" "1" "cold-1" "build-testkit:witness"])

(def restored-command
  ["/bin/sh" "-ec" (str build-script "\ntest -d restored.out/build-testkit/witness")
   "sh" "1" "restored" "build-testkit:witness"])

(def cold-2-command
  ["/bin/sh" "-ec" build-script "sh" "2" "cold-2" "build-testkit:witness"])

(def trace-command
  ["/bin/sh" "-ec"
   (str "for build do\n"
        "  if [ -e \"traces/$build\" ]; then\n"
        "    while IFS= read -r line; do printf '%s %s\\n' \"$build\" \"$line\"; done < \"traces/$build\"\n"
        "  fi\n"
        "done")
   "sh" "missing" "cold-1" "restored" "cold-2"])

(def restored-bundle "restored.out/build-testkit/witness")
(def second-bundle "cold-2.out/build-testkit/witness")
(def runtime-files ["ld-linux-x86-64.so.2" "libc.so.6" "libm.so.6"])
(def bundle-files (into runtime-files ["witness" "witness-real"]))

(def listing-command
  ["/bin/sh" "-ec" listing-script "sh" restored-bundle second-bundle])

(def read-toolchains
  (str "toolchains=\n"
       "while IFS= read -r line; do\n"
       "  case \"$line\" in 'toolchain-root ocaml '*) toolchains=${line#'toolchain-root ocaml '}; break;; esac\n"
       "done < config\n"
       "[ -n \"$toolchains\" ]\n"))

(def same-command
  (into ["/bin/sh" "-ec"
         (str read-toolchains
              "first=$1; second=$2; shift 2\n"
              "for file do tools/inspector same \"$first/$file\" \"$second/$file\"; done\n"
              "for file in ld-linux-x86-64.so.2 libc.so.6 libm.so.6; do\n"
              "  tools/inspector same \"$first/$file\" \"$toolchains/glibc-runtime/lib/$file\"\n"
              "done")
         "sh" restored-bundle second-bundle]
        bundle-files))

(def elf-command ["tools/inspector" "elf" (str restored-bundle "/witness-real")])

(def find-command
  (into ["/bin/sh" "-ec"
         (str read-toolchains
              "exec tools/inspector find \"$PWD/scratch-1\" \"$PWD/scratch-2\" "
              "\"$PWD/ws-1\" \"$PWD/ws-2\" \"$toolchains\" \"$PWD\" -- \"$@\"")
         "sh"]
        (for [bundle [restored-bundle second-bundle] file bundle-files]
          (str bundle "/" file))))

(defn report-actions [result]
  (keep (fn [line]
          (let [[verb label action key] (split line " " 5)]
            (when (contains? #{"executed" "failed" "rejected" "hit"} verb)
              [verb label action key])))
        (split-lines (get result :stdout))))

(defn link-keys [result]
  (keep (fn [[verb label action key]]
          (when (= [verb label action] ["executed" "build-testkit:witness" "link"]) key))
        (report-actions result)))

(defn trace-requests [text]
  (keep (fn [line]
          (when (starts-with? line "request ") (nth (split line " " 3) 1)))
        (split-lines text)))

(defn read-trace [environment build]
  (try (t/read-file environment (str "traces/" build) operation-timeout-ms)
       (catch :test/no-file _ "")))

(defn reports-agree? [build result traces]
  (let [prefix (str build " ")
        requests (trace-requests
                   (apply str (keep (fn [line]
                                      (when (starts-with? line prefix)
                                        (str (subs line (count prefix)) "\n")))
                                    traces)))
        actions (report-actions result)
        reported (keep (fn [[verb _ _ key]] (when (not= verb "hit") key)) actions)
        hits (keep (fn [[verb _ _ key]] (when (= verb "hit") key)) actions)
        keys (into #{} requests)]
    (and (= keys (into #{} reported))
         (= (count keys) (count requests) (count reported))
         (not (some (fn [key] (contains? keys key)) hits)))))

(defn write-fixture [environment text]
  (t/run environment
         (assoc t/plain-fields :arguments (into write-fixture-command [text distribution-field-fixture]))
         operation-timeout-ms))

(defn check-missing [environment]
  (let [original (t/read-file environment distribution-field-fixture operation-timeout-ms)
        lines (split original "\n" -1)
        remaining (remove (fn [line] (includes? line ":distribution")) lines)]
    (is (= 1 (- (count lines) (count remaining))) "the fixture has one distribution field line")
    (try
      (is (= 0 (get (write-fixture environment (join "\n" remaining)) :exit))
          "the fixture is written without its distribution field")
      (let [result (t/run environment (assoc t/plain-fields :arguments missing-command) build-timeout-ms)
            first-line (first (split (or (get result :stderr) "") "\n" 2))]
        (is (= 1 (get result :exit)) (str "missing :distribution is refused: " (get result :stderr)))
        (is (and (string? first-line)
                 (starts-with? first-line "error evaluation-invalid ")
                 (ends-with? first-line ": ocaml-binary: missing field :distribution"))
            "the evaluation-invalid diagnostic names the missing :distribution field")
        (is (empty? (trace-requests (read-trace environment "missing")))
            "the refusal requests no execution")
        result)
      (finally
        (is (= 0 (get (write-fixture environment original) :exit))
            "the original fixture is written back")
        (is (= original (t/read-file environment distribution-field-fixture operation-timeout-ms))
            "the restored fixture has its original bytes")))))

(defn check-builds [builds log]
  (t/with-environment [e builds {} operation-timeout-ms]
    (step log "stores"
      (t/succeeded (t/run e (assoc t/plain-fields :arguments store-command) operation-timeout-ms)))
    (let [missing (step log "missing" (check-missing e))
          cold-1 (step log "cold-1"
                   (let [result (t/succeeded (t/run e (assoc t/plain-fields :arguments cold-1-command) build-timeout-ms))
                         actions (report-actions result)]
                     (is (= [["executed" "build-testkit:witness" "discover"]
                             ["executed" "build-testkit:witness" "ml-witness"]
                             ["executed" "build-testkit:witness" "link"]]
                            (mapv (fn [[verb label action _]] [verb label action]) actions))
                         "the first cold build executes discovery, compilation and the link")
                     (is (= 1 (count (link-keys result))) "the first cold build reports one link key")
                     result))
          restored (step log "restored"
                     (let [result (t/succeeded (t/run e (assoc t/plain-fields :arguments restored-command) build-timeout-ms))]
                       (is (empty? (trace-requests (read-trace e "restored")))
                           "restoring into a fresh output requests no execution")
                       result))
          cold-2 (step log "cold-2"
                   (let [result (t/succeeded (t/run e (assoc t/plain-fields :arguments cold-2-command) build-timeout-ms))
                         keys (link-keys result)]
                     (is (= 1 (count keys)) "the second cold build executes the link exactly once")
                     (is (not= (first (link-keys cold-1)) (first keys))
                         "the two cold link action keys differ")
                     result))]
      (step log "report-and-trace"
        (let [result (t/succeeded (t/run e (assoc t/plain-fields :arguments trace-command) operation-timeout-ms))
              traces (split-lines (get result :stdout))]
          (for [[name report] [["missing" missing] ["cold-1" cold-1]
                               ["restored" restored] ["cold-2" cold-2]]]
            (is (reports-agree? name report traces) (str name " reports exactly the execution requests")))))
      (step log "bundle-files"
        (let [result (t/succeeded
                       (t/run e (merge t/plain-fields {:arguments listing-command :environment {"LC_ALL" "C"}})
                              operation-timeout-ms))]
          (is (= (str expected-listing expected-listing) (get result :stdout))
              "both restored bundles have exactly the expected regular files and executable flags")))
      (step log "bundle-bytes"
        (let [result (t/succeeded (t/run e (assoc t/plain-fields :arguments same-command) operation-timeout-ms))]
          (is (= (apply str (repeat (+ (count bundle-files) (count runtime-files)) "same\n"))
                 (get result :stdout))
              "the cold bundles match each other and the runtime files match the pinned toolchain")))
      (step log "elf"
        (let [result (t/succeeded (t/run e (assoc t/plain-fields :arguments elf-command) operation-timeout-ms))
              [class dynamic interp rpath runpath symtab final] (split (get result :stdout) "\n" -1)
              [tag needed] (split (or dynamic "") " " 2)]
          (is (= 7 (count (split (get result :stdout) "\n" -1))) "the ELF inspection prints six lines")
          (is (= "class ELF64 little-endian x86-64" class) "the program is little-endian x86-64 ELF64")
          (is (and (= "dynamic-dependencies" tag) (string? needed) (not= "" needed)
                   (not (starts-with? needed "0"))
                   (every? (fn [digit] (contains? #{"0" "1" "2" "3" "4" "5" "6" "7" "8" "9"} digit))
                           (split needed "")))
              "the program has at least one dynamic dependency")
          (is (= "interpreter absent" interp) "the ELF interpreter is absent")
          (is (= "rpath absent" rpath) "the ELF RPATH is absent")
          (is (= "runpath absent" runpath) "the ELF RUNPATH is absent")
          (is (= "symbol-table absent" symtab) "the ELF symbol table is absent")
          (is (= "" final) "the ELF report ends with a line feed")))
      (step log "build-paths"
        (let [result (t/succeeded (t/run e (assoc t/plain-fields :arguments find-command) operation-timeout-ms))]
          (is (= "" (get result :stdout)) "neither cold bundle embeds a path of the build"))))))
