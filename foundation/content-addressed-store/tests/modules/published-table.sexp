(ns content-addressed-store.published-table
  (:require [content-addressed-store.cases :refer [box create-store operation-timeout-ms put-blob
                                                  reference-id start-case]]
            [sexp-lang.string :refer [replace split split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def project "repo/foundation/content-addressed-store/")
(def header "| Object | Canonical hex | Id |")
(def separator "|---|---|---|")

(defn- fixture-rows [e]
  (let [text (t/read-file e (str project "tests/canonical.tsv") operation-timeout-ms)
        parts (split (replace text "\r\n" "\n") "\n" -1)
        ; A final LF terminates a line. Any further blank line, or tab, is still significant.
        lines (if (= "" (peek parts)) (pop parts) parts)]
    (mapv (fn [line]
            (let [fields (split line "\t" -1)]
              (is (= 3 (count fields))
                  (str "a line of tests/canonical.tsv has exactly three fields: " (pr-str line)))
              fields))
          lines)))

(defn- table-rows [e]
  (let [lines (split-lines (t/read-file e (str project "docs/canonical.md") operation-timeout-ms))
        table (drop-while (fn [line] (not= header line)) lines)]
    (is (= header (first table)) "the published table starts with | Object | Canonical hex | Id |")
    (is (= separator (second table)) "the published table has its Markdown separator")
    (vec (take-while (fn [line] (not= "" line)) (drop 2 table)))))

(deftest published-table [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (let [fixture (fixture-rows e)
          published (table-rows e)
          c (start-case e "published-table")
          file (str (get c :dir) "/canonical-bytes")]
      (is (and (seq fixture) (= (count fixture) (count published)))
          "the published table has one row for each line of tests/canonical.tsv")
      (create-store e c)
      (for [i (range (count fixture))]
        (let [[object hex id] (nth fixture i)]
          (step log object
            (is (= (str "| " object " | `" hex "` | `" id "` |") (nth published i))
                (str "the published row for " object " has the fixture's three fields in its order"))
            ; A dash represents the empty blob. Tree and node bytes can also be put as blobs:
            ; their canonical bytes have the same id regardless of the storage kind.
            (box e ["write-bytes" file (if (= "-" hex) "" hex)])
            (is (= id (reference-id (put-blob e c file)))
                (str "the canonical bytes of " object ", put in a store, have the id of the row"))))))))
