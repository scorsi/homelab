(ns bootstrap.rust-update
  (:require [bootstrap.cases :refer [box command-timeout-ms file-of file-url host-program
                                     keep-tree kept-as-recorded? kept-outside? kept?]]
            [bootstrap.zig-real :refer [bootstrap command contained real-case]]
            [sexp-lang.string :refer [split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t]))

(defn- name-of [url]
  (last (split url "/")))

(defn- update-pin [e c work verifier archive standard]
  (bootstrap e c "update" [work "rust-x86_64-linux" verifier archive standard]
             command-timeout-ms))

(defn- refused [e pin result diagnostic row]
  (is (= 1 (get result :exit)) row)
  (let [stderr (get result :stderr)
        line (when (string? stderr) (last (split-lines stderr)))]
    (is (and (string? line) (starts-with? (first (split line ": " 2)) diagnostic)) row))
  (is (kept? e pin) row))

(deftest reproduce-pin [host]
  (t/with-environment [e host {} command-timeout-ms]
    (let [c (real-case e)
          pin (str (get c :bootstrap) "/pins/rust-x86_64-linux")
          work (get c :work)
          mirror (str work "/mirror")
          damaged (str work "/tampered")
          reproduced "the update of the pinned release gives the pin of the repository"
          modified "an archive that was changed is refused"
          different "an archive of another release is refused"
          verifier (host-program e c "gpgv")
          curl (host-program e c "curl")
          archive (first (split-lines (file-of e c (str pin "/archive.url") reproduced)))
          standard (first (split-lines (file-of e c (str pin "/rust-std.url") reproduced)))
          original (str mirror "/" (name-of archive))
          tampered (str damaged "/" (name-of archive))
          renamed (str mirror "/rustc-0.0.1-x86_64-unknown-linux-gnu.tar.xz")
          local-std (file-url (str mirror "/" (name-of standard)))]
      (keep-tree e pin)
      (is (= 0 (get (update-pin e c (str work "/same") verifier archive standard) :exit))
          reproduced)
      (is (kept-as-recorded? e pin) reproduced)
      (box e ["mkdir" mirror damaged])
      (for [url [archive (str archive ".asc") standard (str standard ".asc")]]
        (let [path (str mirror "/" (name-of url))
              result (command e c (get c :environment)
                              [curl "-q" "--fail" "--silent" "--show-error"
                               "--proto" "=https,file" "--output" path "--" url]
                              command-timeout-ms)]
          (is (= 0 (get result :exit)) modified)))
      (box e ["copy" original tampered ";" "copy" (str original ".asc") (str tampered ".asc")
              ";" "patch" tampered "4096" "01"])
      (keep-tree e pin)
      (refused e pin (update-pin e c (str work "/changed") verifier (file-url tampered) local-std)
               "signature verification failed" modified)
      (box e ["copy" original renamed ";" "copy" (str original ".asc") (str renamed ".asc")])
      (keep-tree e pin)
      (refused e pin (update-pin e c (str work "/other") verifier (file-url renamed) local-std)
               "archive is not " different)
      (contained e c (fn [] (kept-outside? e (get c :repo) pin))))))
