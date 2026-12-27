(ns bootstrap.pins
  (:require [bootstrap.cases :refer [box command-timeout-ms file-url only-run relative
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

(defn- read-text [e c path]
  (t/read-file e (relative c path) command-timeout-ms))

(defn- fixture-path [c fixture]
  (str (get c :fixtures) "/" fixture))

(defn- digest [e c fixture]
  (subs (read-text e c (str (fixture-path c fixture) ".digest")) 0 64))

(defn- fixture-bytes? [e c path fixture]
  (= (t/read-bytes e (relative c path) command-timeout-ms)
     (t/read-bytes e (relative c (fixture-path c fixture)) command-timeout-ms)))

(defn- cache-bytes? [e c fixture]
  (fixture-bytes? e c (str (get c :work) "/cache/sha256/" (digest e c fixture)) fixture))

(defn- manifest? [e c directory [artifact file fixture]]
  (= (str (digest e c fixture) "  " file "\n")
     (read-text e c (str directory "/" artifact ".sha256"))))

(defn- snapshot? [e c directory [artifact _ fixture :as entry]]
  (and (manifest? e c directory entry)
       (= (str (file-url (fixture-path c fixture)) "\n")
          (read-text e c (str directory "/" artifact ".url")))))

(defn- generation [e c run]
  (read-text e c (str run "/zig/distribution/generation")))

(defn- exchanged? [e marker]
  (= (str marker " file plain 0\n") (get (box e ["list" marker]) :stdout)))

(defn- fetch [e c path pins]
  (script e c path "fetch" (into [(get c :work)] pins)))

(deftest new-key [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-case e)
          active (pin c zig)]
      (write-pin e active zig-a)
      (let [first-run (run-directory (fetch e c (get c :host) [zig]))]
        (write-pin e active zig-b)
        (let [second-run (run-directory (fetch e c (get c :host) [zig]))]
          (is (and (not= first-run second-run)
                   (= "A\n" (generation e c first-run))
                   (= "B\n" (generation e c second-run)))
              "the two fetches pass, each with its generation")
          (is (cache-bytes? e c "pins/b.tar.xz") "a changed pin has a new key in the cache")
          (is (cache-bytes? e c "pins/a.tar.xz") "the old entry is left as it was"))))))

(deftest generations [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-case e)
          home (get c :root)
          active (pin c zig)
          next-pin (str home "/next")
          marker (str home "/exchanged")]
      (write-pin e active zig-a)
      (write-pin e next-pin zig-b)
      (let [path (stand-in e c "cp" [(str "once " marker)
                                     (str "exchange " next-pin " " active)
                                     "end"
                                     (str "exec-in " (get c :host) " cp")])
            run (run-directory (fetch e c (str path ":" (get c :host)) [zig]))]
        (is (and (exchanged? e marker) (manifest? e c active (first zig-b)))
            "the pin was exchanged while it was read")
        (is (and (snapshot? e c (str run "/pins/" zig) (first zig-a))
                 (= "A\n" (generation e c run)))
            "a run has one generation of a pin, the one that was active when it started")
        (is (cache-bytes? e c "pins/a.tar.xz") "what was fetched is kept under its digest")))))

(deftest several-artifacts [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (start-case e)
          home (get c :root)
          active (pin c glibc)
          next-pin (str home "/next")
          marker (str home "/exchanged")
          artifacts (glibc-artifacts "a")
          next-artifacts (glibc-artifacts "b")]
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
        (is (and (= 1 (get result :exit)) (string? stderr)
                 (= "unreadable Debian package: libc6.deb" (last (split-lines stderr))))
            (str "the script went through its fetches, and stopped where it first asks the compiler"
                 ": " stderr))
        (let [run (only-run e (get c :work))]
          (is (= "A\n" (generation e c run))
              "the script went through its fetches, and stopped where it first asks the compiler")
          (is (and (exchanged? e marker) (manifest? e c active (second next-artifacts)))
              "the pin was exchanged after its first artifact was reached")
          (is (every? (fn [[_ file fixture :as entry]]
                        (and (snapshot? e c (str run "/pins/" glibc) entry)
                             (fixture-bytes? e c (str run "/" file) fixture)))
                      artifacts)
              "every artifact of a pin is of one generation"))))))
