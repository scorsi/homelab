(ns sexp-lang.string-test
  (:require [sexp-lang.test :refer [deftest is testing]]
            [sexp-lang.string :as str]))

(deftest blank?-test []
  (is (= true (str/blank? "")))
  (is (= true (str/blank? " \t\n\r\u000c\u000b")))
  (is (= false (str/blank? " , ")))
  (is (= false (str/blank? "\u00a0")))
  (is (= false (str/blank? " é ")))
  (let [failure (is (thrown? :type (str/blank? 1)))]
    (is (str/starts-with? (ex-message failure) "blank?:"))))

(deftest join-test []
  (is (= "aé🙂" (str/join ["a" "é" "🙂"])))
  (is (= "aé🙂" (str/join "" ["a" "é" "🙂"])))
  (is (= "|a||é|" (str/join "|" '("" "a" "" "é" ""))))
  (is (= "a🙂é" (str/join "🙂" #{"é" "a"})))
  (is (= "only" (str/join "," ["only"])))
  (is (= "" (str/join [])))
  (is (= "" (str/join "," [])))
  (is (= "" (str/join nil)))
  (is (= "" (str/join "," nil)))
  (is (thrown? :type (str/join "abc")))
  (is (thrown? :type (str/join "," 1))))

(deftest split-test []
  (testing "literal separators, edge empties and repeated delimiters"
    (is (= ["" "a" "" "é"] (str/split "|a||é||" "|")))
    (is (= [""] (str/split "" "|" 2)))
    (is (= [] (str/split "||" "|")))
    (is (= ["one" "two" "three"] (str/split "one..two..three" "..")))
    (is (= ["a" "b" "c"] (str/split "a🙂b🙂c" "🙂")))
    (is (= ["whole"] (str/split "whole" ","))))
  (testing "positive limits keep trailing empties and leave the remainder intact"
    (is (= ["|a||"] (str/split "|a||" "|" 1)))
    (is (= ["" "a||"] (str/split "|a||" "|" 2)))
    (is (= ["" "a" "|"] (str/split "|a||" "|" 3)))
    (is (= ["" "a" "" ""] (str/split "|a||" "|" 4)))
    (is (= ["a" ""] (str/split "a," "," 10))))
  (testing "an empty separator splits by Unicode scalar value"
    (is (= ["a" "é" "🙂" "z"] (str/split "aé🙂z" ""))))
  (is (thrown? :type (str/split [] ",")))
  (is (thrown? :type (str/split "a,b" :comma)))
  (is (thrown? :type (str/split "a,b" "," "2"))))

(deftest split-lines-test []
  (is (= ["é" "b" "🙂"] (str/split-lines "é\r\nb\n🙂")))
  (is (= ["" "first" "" "last"] (str/split-lines "\nfirst\r\n\r\nlast")))
  (is (= ["a\rb" "c"] (str/split-lines "a\rb\nc")))
  (is (= ["first"] (str/split-lines "first\r\n")))
  (is (= ["a\u2028b,c"] (str/split-lines "a\u2028b,c")))
  (is (thrown? :type (str/split-lines ["line"]))))

(deftest trim-test []
  (is (= "é x" (str/trim " \t\n\r\u000c\u000bé x\u000b\u000c\r\n\t ")))
  (is (= ",é," (str/trim " ,é, ")))
  (is (= "\u00a0é\u00a0" (str/trim " \u00a0é\u00a0 ")))
  (is (= "" (str/trim " \t\n\r\u000c\u000b")))
  (is (= "" (str/trim "")))
  (let [failure (is (thrown? :type (str/trim :text)))]
    (is (str/starts-with? (ex-message failure) "trim:"))))

(deftest triml-test []
  (is (= "é \t" (str/triml " \t\n\r\u000c\u000bé \t")))
  (is (= ", é " (str/triml " \t, é ")))
  (is (= "\u00a0é" (str/triml " \u00a0é")))
  (is (= "" (str/triml "\t \n")))
  (is (= "" (str/triml "")))
  (is (thrown? :type (str/triml 1))))

(deftest trimr-test []
  (is (= " \té" (str/trimr " \té\u000b\u000c\r\n\t ")))
  (is (= " é ," (str/trimr " é ,\t ")))
  (is (= "é\u00a0" (str/trimr "é\u00a0 ")))
  (is (= "" (str/trimr "\t \n")))
  (is (= "" (str/trimr "")))
  (is (thrown? :type (str/trimr 1))))

(deftest trim-newline-test []
  (is (= "\r\né\n🙂" (str/trim-newline "\r\né\n🙂\r\n\n\r")))
  (is (= "é \t\u000c\u000b" (str/trim-newline "é \t\u000c\u000b\r\n")))
  (is (= "é\n " (str/trim-newline "é\n ")))
  (is (= "" (str/trim-newline "\n\r\r\n")))
  (is (= "" (str/trim-newline "")))
  (is (thrown? :type (str/trim-newline 1))))

(deftest lower-case-test []
  (is (= "az Éé Ωω 🙂" (str/lower-case "AZ Éé Ωω 🙂")))
  (is (= "abc123!" (str/lower-case "AbC123!")))
  (is (= "" (str/lower-case "")))
  (is (thrown? :type (str/lower-case :abc))))

(deftest upper-case-test []
  (is (= "AZ Éé Ωω 🙂" (str/upper-case "az Éé Ωω 🙂")))
  (is (= "ABC123!" (str/upper-case "AbC123!")))
  (is (= "" (str/upper-case "")))
  (is (thrown? :type (str/upper-case :abc))))

(deftest capitalize-test []
  (is (= "Abc Éé 🙂" (str/capitalize "aBC Éé 🙂")))
  (is (= "éabc" (str/capitalize "éABC")))
  (is (= " z" (str/capitalize " Z")))
  (is (= "A" (str/capitalize "a")))
  (is (= "" (str/capitalize "")))
  (is (thrown? :type (str/capitalize :abc))))

(deftest starts-with?-test []
  (is (= true (str/starts-with? "🙂éabc" "🙂é")))
  (is (= true (str/starts-with? "abc" "")))
  (is (= true (str/starts-with? "" "")))
  (is (= false (str/starts-with? "" "abc")))
  (is (= false (str/starts-with? "abc" "Ab")))
  (is (thrown? :type (str/starts-with? [] "")))
  (is (thrown? :type (str/starts-with? "abc" :a))))

(deftest ends-with?-test []
  (is (= true (str/ends-with? "abcé🙂" "é🙂")))
  (is (= true (str/ends-with? "abc" "")))
  (is (= true (str/ends-with? "" "")))
  (is (= false (str/ends-with? "" "abc")))
  (is (= false (str/ends-with? "abc" "BC")))
  (is (thrown? :type (str/ends-with? [] "")))
  (is (thrown? :type (str/ends-with? "abc" :c))))

(deftest includes?-test []
  (is (= true (str/includes? "aé🙂z" "é🙂")))
  (is (= true (str/includes? "a.b" ".")))
  (is (= true (str/includes? "" "")))
  (is (= false (str/includes? "" "a")))
  (is (= false (str/includes? "aé🙂z" "É🙂")))
  (is (thrown? :type (str/includes? [] "")))
  (is (thrown? :type (str/includes? "abc" :b))))

(deftest replace-test []
  (is (= "XéXXX" (str/replace "🙂é🙂🙂🙂" "🙂" "X")))
  (is (= "XXa" (str/replace "aaaaa" "aa" "X")))
  (is (= "a\\$b\\$" (str/replace "a.b." "." "\\$")))
  (is (= "bc" (str/replace "abaca" "a" "")))
  (is (= "unchanged" (str/replace "unchanged" "z" "X")))
  (is (= "" (str/replace "" "a" "X")))
  (let [failure (is (thrown? :type (str/replace [] "a" "b")))]
    (is (str/starts-with? (ex-message failure) "replace:")))
  (is (thrown? :type (str/replace "abc" :a "b")))
  (is (thrown? :type (str/replace "abc" "a" 1))))

(deftest replace-first-test []
  (is (= "Xé🙂🙂" (str/replace-first "🙂é🙂🙂" "🙂" "X")))
  (is (= "Xaaa" (str/replace-first "aaaaa" "aa" "X")))
  (is (= "a\\$b." (str/replace-first "a.b." "." "\\$")))
  (is (= "baca" (str/replace-first "abaca" "a" "")))
  (is (= "unchanged" (str/replace-first "unchanged" "z" "X")))
  (is (= "" (str/replace-first "" "a" "X")))
  (is (thrown? :type (str/replace-first [] "a" "b")))
  (is (thrown? :type (str/replace-first "abc" :a "b")))
  (is (thrown? :type (str/replace-first "abc" "a" 1))))

(deftest reverse-string-test []
  (is (= "🙂éa" (str/reverse-string "aé🙂")))
  (is (= "\u0301e" (str/reverse-string "e\u0301")))
  (is (= "a a" (str/reverse-string "a a")))
  (is (= "" (str/reverse-string "")))
  (let [failure (is (thrown? :type (str/reverse-string ["a"])))]
    (is (str/starts-with? (ex-message failure) "reverse-string:"))))

(deftest last-index-of-test []
  (is (= 3 (str/last-index-of "a🙂é🙂é" "🙂é")))
  (is (= 1 (str/last-index-of "a🙂é🙂é" "🙂é" 2)))
  (is (= 3 (str/last-index-of "a🙂é🙂é" "🙂é" 3)))
  (is (= 2 (str/last-index-of "aaaa" "aa")))
  (is (= 1 (str/last-index-of "aaaa" "aa" 1)))
  (is (= nil (str/last-index-of "a🙂é" "🙂" 0)))
  (is (= nil (str/last-index-of "abc" "z")))
  (is (= nil (str/last-index-of "" "z")))
  (is (= 0 (str/last-index-of "" "")))
  (is (= 3 (str/last-index-of "aé🙂" "")))
  (is (= 1 (str/last-index-of "aé🙂" "" 1)))
  (is (thrown? :type (str/last-index-of [] "z")))
  (is (thrown? :type (str/last-index-of "abc" :z)))
  (is (thrown? :type (str/last-index-of "abc" "a" "0"))))
