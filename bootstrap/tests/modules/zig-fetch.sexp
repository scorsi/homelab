(ns bootstrap.zig-fetch
  (:require [bootstrap.cases :refer [box bytes-of command-timeout-ms file-of file-url keep-tree
                                     kept? no-host-compiler prerequisites restricted-path
                                     run-directory script stand-in start-case write-pin]]
            [sexp-lang.string :refer [ends-with? includes? join split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(def ^:private zig "zig-x86_64-linux")
(def ^:private release-name "zig-x86_64-linux-0.17.1.tar.xz")
(def ^:private fixture (str "zig/" release-name))
(def ^:private compiler-message "fetch unexpectedly ran the fixture compiler")

(defn- start-zig [e]
  (let [c (start-case e)]
    (assoc c
           :pin (str (get c :bootstrap) "/pins/" zig)
           :release (str (get c :fixtures) "/" fixture)
           :absent (file-url (str (get c :root) "/absent/" release-name))
           :tools (restricted-path e c prerequisites))))

(defn- urls [e c mirrors]
  (box e ["write" (str (get c :pin) "/archive.url") (str (join "\n" mirrors) "\n")]))

(defn- pin-release [e c]
  (write-pin e (get c :pin) [["archive" "archive.tar.xz" fixture]]))

(defn- pin-mirrors [e c]
  (pin-release e c)
  (urls e c [(get c :absent) (file-url (get c :release))]))

(defn- fetch [e c path work]
  (script e c path "fetch" [work zig]))

(defn- refused [result status diagnostic row]
  (is (= status (get result :exit)) row)
  (let [stderr (get result :stderr)]
    (is (and (string? stderr) (includes? stderr diagnostic)) row)))

(defn- reported-run [result row]
  (try
    (run-directory result)
    (catch :test/failure _
      (is false row))))

(defn- listed [e paths]
  (get (box e (into ["list"] paths)) :stdout))

(defn- named-under? [e directory name]
  (some (fn [line]
          (ends-with? (first (split line " " 2)) (str "/" name)))
        (split-lines (listed e [directory]))))

(defn- executable? [e path]
  (starts-with? (listed e [path]) (str path " file executable ")))

(defn- cache-entry [e c work row]
  (let [digest (subs (file-of e c (str (get c :release) ".digest") row) 0 64)]
    (str work "/cache/sha256/" digest)))

(defn- same-bytes? [e c actual expected row]
  (= (bytes-of e c actual row) (bytes-of e c expected row)))

(deftest inputs [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-zig e)
          work (get c :work)
          tools (get c :tools)
          arity "a fetch without its two arguments is refused"
          unknown "a pin that is none of the four is refused"
          prerequisite "a program that the fetch needs and that is missing is named"
          untouched "nothing was started for any of them"]
      (pin-mirrors e c)
      (refused (script e c tools "fetch" []) 2 "usage: fetch.sh" arity)
      (refused (script e c tools "fetch" [(str work "/missing-pin")])
               2 "usage: fetch.sh" arity)
      (refused (script e c tools "fetch" [(str work "/unknown") "../zig"])
               1 "unsupported pin" unknown)
      (let [reduced (restricted-path e c (remove (fn [name] (= "xz" name)) prerequisites))]
        (refused (fetch e c reduced (str work "/missing-xz"))
                 1 "missing prerequisite: xz" prerequisite))
      (is (not (named-under? e work "zig")) untouched)
      (no-host-compiler e c untouched))))

(deftest update-inputs [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-zig e)
          work (str (get c :work) "/u")
          tools (get c :tools)
          sig (file-url (str (get c :root) "/absent/release.minisig"))
          absent (get c :absent)
          active (get c :pin)
          arity "an update without its verifier, or without an archive, is refused"]
      (pin-mirrors e c)
      (keep-tree e active)
      (refused (script e c tools "update" [work "../zig"])
               1 "unsupported pin" "a pin that is none of the four is refused")
      (refused (script e c tools "update" [work zig sig absent]) 1 "usage: update.sh" arity)
      (refused (script e c tools "update" [work zig "/nowhere/minisign" sig])
               1 "usage: update.sh" arity)
      (refused (script e c tools "update" [work zig "minisign" sig absent])
               1 "absolute path" "the verifier is an absolute path")
      (is (kept? e active) "the pin is as it was"))))

(deftest fallback-and-isolation [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-zig e)
          work (str (get c :work) "/fallback")
          installed "the launcher and the distribution are there, executable"
          isolated "nothing of the toolchain was started, and no compiler of the host"]
      (pin-mirrors e c)
      (let [result (fetch e c (get c :tools) work)]
        (is (= 0 (get result :exit)) "the second URL is taken when the first fails")
        (let [run (reported-run result installed)]
          (is (and (executable? e (str run "/zig/run.sh"))
                   (executable? e (str run "/zig/distribution/zig")))
              installed))
        (is (not (named-under? e (get c :work) "started")) isolated)
        (let [stderr (get result :stderr)]
          (is (and (string? stderr) (not (includes? stderr compiler-message))) isolated))
        (no-host-compiler e c isolated)))))

(deftest cache-reuse [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-zig e)
          work (str (get c :work) "/reuse")
          tools (get c :tools)
          reused "an archive that was fetched is not fetched again"
          fresh "it is verified again, and unpacked anew"]
      (pin-mirrors e c)
      (let [first-fetch (fetch e c tools work)]
        (is (= 0 (get first-fetch :exit)) reused)
        (urls e c [(get c :absent)])
        (let [second-fetch (fetch e c tools work)]
          (is (= 0 (get second-fetch :exit)) reused)
          (let [first-run (reported-run first-fetch fresh)
                second-run (reported-run second-fetch fresh)]
            (is (and (not= first-run second-run)
                     (executable? e (str second-run "/zig/distribution/zig")))
                fresh)))))))

(deftest all-urls-fail [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-zig e)
          work (str (get c :work) "/all-fail")]
      (pin-release e c)
      (urls e c [(get c :absent)])
      (refused (fetch e c (get c :tools) work)
               1 "all archive URLs failed" "the fetch fails and says why")
      (is (not (named-under? e work "zig")) "nothing was unpacked"))))

(deftest rejected-before-extraction [host log]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-zig e)
          base (get c :work)
          tampered (str (get c :root) "/tampered.tar.xz")
          refused-checksum "the fetch is refused for the checksum"
          unpacked "nothing was unpacked"
          preserved "a bad entry of the cache is left for whoever looks"]
      (box e ["copy" (get c :release) tampered ";" "append" tampered "!" "1"])
      (for [state ["archive" "cache" "checksum"]]
        (let [work (str base "/bad-" state)
              cache (cache-entry e c work refused-checksum)]
          (t/step log state
            (pin-release e c)
            (case state
              "archive" (urls e c [(file-url tampered)])
              "cache" (box e ["mkdir" (str work "/cache/sha256") ";" "copy" tampered cache])
              "checksum" (box e ["write" (str (get c :pin) "/archive.sha256")
                                  "0000000000000000000000000000000000000000000000000000000000000000  archive.tar.xz\n"]))
            (refused (fetch e c (get c :tools) work) 1 "archive checksum mismatch" refused-checksum)
            (is (not (named-under? e work "zig")) unpacked)
            (when (= state "cache")
              (is (same-bytes? e c cache tampered preserved) preserved))))))))

(deftest interrupted-cache [host log]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-zig e)
          killed "the fetch was killed at that move"
          whole "the cache has the whole archive or nothing"
          retry "the fetch again, without the stand-in, passes on what was left"
          move (str "run-in " (get c :host) " mv")
          kill ["signal-parent SIGKILL" "exit 0"]]
      (pin-release e c)
      (for [[edge lines] [["before" kill] ["after" (into [move] kill)]]]
        (t/step log edge
          (let [work (str (get c :work) "/cache-" edge)
                cache (cache-entry e c work whole)
                path (if (= edge "before")
                       (stand-in e c "mv" lines)
                       (let [path (str (get c :root) "/path")]
                         (box e ["write" (str path "/mv.plan") (str (join "\n" lines) "\n")])
                         path))
                tools (get c :tools)
                result (fetch e c (str path ":" tools) work)]
            (is (and (= 9 (get result :signal)) (nil? (get result :exit))) killed)
            (if (= edge "before")
              (is (= (str cache " absent\n") (listed e [cache])) whole)
              (is (same-bytes? e c cache (get c :release) whole) whole))
            (is (= 0 (get (fetch e c tools work) :exit)) retry)
            (is (same-bytes? e c cache (get c :release) retry) retry)))))))
