(ns bootstrap.zig-real
  "Fetches pinned Zig; shares the environment and containment checks of the real replays."
  (:require [bootstrap.cases :refer [box command-timeout-ms file-of keep-tree kept?
                                     no-host-compiler only-run prerequisites relative restricted-path
                                     run-directory start-case]]
            [sexp-lang.string :refer [ends-with? split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(defn real-case [e]
  (let [c (start-case e)
        home (str (get c :root) "/home")
        temp (str (get c :root) "/tmp")
        tools (restricted-path e c prerequisites)]
    (box e ["mkdir" home temp])
    (keep-tree e (get c :repo))
    (assoc c :environment {"HOME" home "TMPDIR" temp "LC_ALL" "C" "PATH" tools})))

(defn command [e c environment arguments timeout-ms]
  (t/run e {:arguments arguments :directory (relative c (get c :work))
            :environment environment :input nil} timeout-ms))

(defn bootstrap [e c file arguments timeout-ms]
  (command e c (get c :environment)
           (into ["/bin/sh" (str (get c :bootstrap) "/tools/" file ".sh")] arguments)
           timeout-ms))

(defn- run-path [result row]
  ;; The reported location is an input to the filesystem checks. A recursive
  ;; list of these distributions can exceed the runner's stream limit.
  (try
    (run-directory result)
    (catch :test/failure _
      (is false row))))

(defn kind [e path]
  (let [listing (get (box e ["list" path]) :stdout)]
    (when (string? listing)
      (subs (first (split-lines listing)) (inc (count path))))))

(defn executable? [e path]
  (let [entry (kind e path)]
    (and (string? entry) (starts-with? entry "file executable "))))

(defn checked-run [e c result toolchains]
  (let [row "the command leaves one run directory, the one that it names"
        work (get c :work)
        prefix (str work "/run.")
        run (run-path result row)]
    (is (and (starts-with? run prefix)
             (nil? (index-of (subs run (count prefix)) "/")))
        row)
    ;; Park only the named run's large distributions. Leave every run.*
    ;; directory itself in place, so only-run counts even an empty second one.
    (let [moves (keep (fn [toolchain]
                        (let [from (str run "/" toolchain "/distribution")
                              entry (kind e from)]
                          (when (or (nil? entry) (= "directory" entry))
                            [from (str (get c :root) "/saved-" toolchain)])))
                      toolchains)]
      (for [[from to] moves] (box e ["rename" from to]))
      (try
        (is (= run (try
                     (only-run e work)
                     (catch :test/failure _
                       (is false row))))
            row)
        (finally
          (for [[from to] moves] (box e ["rename" to from])))))
    run))

(defn contained
  ([e c]
   (contained e c (fn [] (kept? e (get c :repo)))))
  ([e c checkout-same?]
   (no-host-compiler e c "no compiler of the host was started")
   (let [env (get c :environment)
         row "nothing was written in the home or in the temporary directory of the caller"]
     (for [path [(get env "HOME") (get env "TMPDIR")]]
       (let [listing (get (box e ["list" path]) :stdout)]
         (is (and (string? listing)
                  (= ["directory"] (mapv (fn [line] (subs line (inc (count path))))
                                         (split-lines listing))))
             row))))
   (is (checkout-same?) "the checkout is as it was")))

(defn- only-first-zig? [e c run]
  (let [work (get c :work)
        zig (str run "/zig")
        saved (str (get c :root) "/first-zig")
        prefix (str work "/run.")
        suffix "/zig directory"]
    ;; Preserve the first installation while listing the rest of the work
    ;; directory. The first run's Zig files alone exceed one MiB of listing.
    (when (executable? e (str zig "/distribution/zig"))
      (box e ["rename" zig saved])
      (try
        (let [listing (get (box e ["list" work]) :stdout)]
          (and (string? listing)
               (not-any? (fn [line]
                           (and (starts-with? line prefix) (ends-with? line suffix)
                                (nil? (index-of (subs line (count prefix)
                                                      (- (count line) (count suffix))) "/"))))
                         (split-lines listing))))
        (finally
          (box e ["rename" saved zig]))))))

(deftest pinned-release [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (real-case e)
          arguments [(get c :work) "zig-x86_64-linux"]
          fetched "the fetch of the pinned release passes"
          rejected "a damaged entry of the cache is refused, and nothing is unpacked"
          result (bootstrap e c "fetch" arguments command-timeout-ms)]
      (is (= 0 (get result :exit)) fetched)
      (let [run (checked-run e c result ["zig"])
            manifest (str (get c :bootstrap) "/pins/zig-x86_64-linux/archive.sha256")]
        (is (and (executable? e (str run "/zig/run.sh"))
                 (executable? e (str run "/zig/distribution/zig")))
            fetched)
        (let [digest (first (split (file-of e c manifest rejected) " " 2))]
          (box e ["patch" (str (get c :work) "/cache/sha256/" digest) "0" "00"]))
        (let [result (bootstrap e c "fetch" arguments command-timeout-ms)]
          (is (= 1 (get result :exit)) rejected)
          (is (= "archive checksum mismatch: archive.tar.xz"
                 (when-let [stderr (get result :stderr)] (last (split-lines stderr))))
              rejected)
          (is (only-first-zig? e c run) rejected)))
      (contained e c))))
