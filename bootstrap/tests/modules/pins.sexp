(ns bootstrap.pins
  (:require [bootstrap.cases :refer [bytes-of command-timeout-ms file-of file-url only-run
                                     run-directory script stand-in start-case write-pin]]
            [sexp-lang.string :refer [split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(def ^:private zig "zig-x86_64-linux")
(def ^:private glibc "glibc-runtime-x86_64-linux")
(def ^:private rust "rust-x86_64-linux")
(def ^:private zig-a [["archive" "archive.tar.xz" "pins/a.tar.xz"]])
(def ^:private zig-b [["archive" "archive.tar.xz" "pins/b.tar.xz"]])

(defn- pin [c name]
  (str (get c :bootstrap) "/pins/" name))

(defn- glibc-artifacts [generation]
  (mapv (fn [artifact] [artifact (str artifact ".deb") (str "pins/" generation "-" artifact)])
        ["libc6" "zlib1g" "libgcc-s1"]))

(defn- fixture-path [c fixture]
  (str (get c :fixtures) "/" fixture))

(defn- digest [e c fixture row]
  (subs (file-of e c (str (fixture-path c fixture) ".digest") row) 0 64))

(defn- fixture-bytes? [e c path fixture row]
  (= (bytes-of e c path row)
     (bytes-of e c (fixture-path c fixture) row)))

(defn- cache-bytes? [e c fixture row]
  (fixture-bytes? e c (str (get c :work) "/cache/sha256/" (digest e c fixture row)) fixture row))

(defn- manifest? [e c directory [artifact file fixture] row]
  (= (str (digest e c fixture row) "  " file "\n")
     (file-of e c (str directory "/" artifact ".sha256") row)))

(defn- snapshot? [e c directory [artifact _ fixture :as entry] row]
  (and (manifest? e c directory entry row)
       (= (str (file-url (fixture-path c fixture)) "\n")
          (file-of e c (str directory "/" artifact ".url") row))))

(defn- generation [e c run row]
  (file-of e c (str run "/zig/distribution/generation") row))

(defn- fetch [e c path pins]
  (script e c path "fetch" (into [(get c :work)] pins)))

(defn- successful-run [result row]
  (is (= 0 (get result :exit)) row)
  (try
    (run-directory result)
    (catch :test/failure _
      (is false row))))

(deftest new-key [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-case e)
          active (pin c zig)
          passing "the two fetches pass, each with its generation"
          changed "a changed pin has a new key in the cache"
          previous "the old entry is left as it was"]
      (write-pin e active zig-a)
      (let [first-run (successful-run (fetch e c (get c :host) [zig]) passing)]
        (write-pin e active zig-b)
        (let [second-run (successful-run (fetch e c (get c :host) [zig]) passing)]
          (is (and (not= first-run second-run)
                   (= "A\n" (generation e c first-run passing))
                   (= "B\n" (generation e c second-run passing)))
              passing)
          (is (cache-bytes? e c "pins/b.tar.xz" changed) changed)
          (is (cache-bytes? e c "pins/a.tar.xz" previous) previous))))))

(deftest generations [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-case e)
          home (get c :root)
          active (pin c zig)
          next-pin (str home "/next")
          marker (str home "/exchanged")
          exchanged "the pin was exchanged by the copy that read it"
          single "a run has one generation of a pin, the one that was active when it started"
          cached "what was fetched is kept under its digest"]
      (write-pin e active zig-a)
      (write-pin e next-pin zig-b)
      (let [path (stand-in e c "cp" ["when-argument archive.sha256"
                                     (str "exchange " next-pin " " active)
                                     (str "mark " marker)
                                     "end"
                                     (str "exec-in " (get c :host) " cp")])
            run (successful-run (fetch e c (str path ":" (get c :host)) [zig]) single)]
        (is (and (= "" (file-of e c marker exchanged))
                 (manifest? e c active (first zig-b) exchanged))
            exchanged)
        (is (and (snapshot? e c (str run "/pins/" zig) (first zig-a) single)
                 (= "A\n" (generation e c run single)))
            single)
        (is (cache-bytes? e c "pins/a.tar.xz" cached) cached)))))

(deftest several-artifacts [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-case e)
          home (get c :root)
          active (pin c glibc)
          next-pin (str home "/next")
          marker (str home "/exchanged")
          artifacts (glibc-artifacts "a")
          next-artifacts (glibc-artifacts "b")
          stopped "the script went through its fetches, and stopped where it first asks the compiler"
          exchanged "the pin was exchanged after its first artifact was reached"
          single "every artifact of a pin is of one generation"]
      (write-pin e (pin c zig) zig-a)
      (write-pin e (pin c rust) [["archive" "archive.tar.xz" "pins/a.tar.xz"]
                               ["rust-std" "rust-std.tar.xz" "pins/b.tar.xz"]])
      (write-pin e active artifacts)
      (write-pin e next-pin next-artifacts)
      (let [path (stand-in e c "cp" ["when-argument libc6.sha256"
                                     (str "exchange " next-pin " " active)
                                     (str "mark " marker)
                                     "end"
                                     (str "exec-in " (get c :host) " cp")])
            result (fetch e c (str path ":" (get c :host)) [rust zig])
            stderr (get result :stderr)]
        (is (= 1 (get result :exit)) stopped)
        (is (and (string? stderr)
                 (= "unreadable Debian package: libc6.deb" (last (split-lines stderr))))
            stopped)
        (let [run (try
                    (only-run e (get c :work))
                    (catch :test/failure _
                      (is false stopped)))]
          (is (= "A\n" (generation e c run stopped)) stopped)
          (is (and (= "" (file-of e c marker exchanged))
                   (manifest? e c active (second next-artifacts) exchanged))
              exchanged)
          (is (every? (fn [[_ file fixture :as entry]]
                        (and (snapshot? e c (str run "/pins/" glibc) entry single)
                             (fixture-bytes? e c (str run "/" file) fixture single)))
                      artifacts)
              single))))))
