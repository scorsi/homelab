(ns sexp-lang.string
  "Functions on strings. The reverse of a string is reverse-string, because a module cannot define
  reverse, a name of sexp-lang.core. For the same reason index-of is not here: it is a function of
  the kernel, which every module has."
  {:export :public})

(defn- type-error [function n what x]
  (error :type
         (str function ": argument " n ": expected " what ", got " (subs (pr-str (type x)) 1))
         nil))

(defn- check [function n wanted what x]
  (if (= (type x) wanted)
    x
    (throw (type-error function n what x))))

(defn- check-string [function n x]
  (check function n :string "a string" x))

(defn- check-sequence [function n x]
  (if (or (nil? x) (coll? x))
    x
    (throw (type-error function n "a sequence" x))))

; The string of a list of scalar values in reverse order.
(defn- reversed-text [items]
  (from-codepoints (reverse items)))

; Parts.

; The list of what follows prefix in items, or nil when items does not start with it.
(defn- after-prefix [prefix items]
  (loop [prefix prefix items items]
    (cond
      (nil? (seq prefix)) items
      (nil? (seq items)) nil
      (= (first prefix) (first items)) (recur (rest prefix) (rest items))
      :else nil)))

; The vector of the parts of s between the occurrences of separator, left to right: at most limit
; parts unless it is nil. An empty separator is found after each character.
(defn- parts-of [s separator limit]
  (if (nil? (index-of s separator))
    [s]
    (let [separator (seq (codepoints separator))]
      (loop [items (seq (codepoints s)) part () parts [] limit limit]
        (let [following (cond
                          (= limit 1) nil
                          separator (after-prefix separator items)
                          (seq part) items
                          :else nil)]
          (cond
            following (recur following
                             ()
                             (conj parts (reversed-text part))
                             (when limit (dec limit)))
            (seq items) (recur (rest items) (conj part (first items)) parts limit)
            :else (conj parts (reversed-text part))))))))

(defn- without-trailing-empty [parts]
  (if (= (peek parts) "")
    (recur (pop parts))
    parts))

(defn join
  "The string of the items of coll, as str writes them, with separator between them."
  ([coll] (apply str (check-sequence "join" 1 coll)))
  ([separator coll] (apply str (interpose separator (check-sequence "join" 2 coll)))))

(defn split
  "The vector of the parts of s between the occurrences of the string separator. Without limit, or
  with 0, the empty strings at the end are left out; a positive limit is the greatest number of
  parts, the last one having the rest of s; with a negative one there is no limit."
  ([s separator] (split s separator 0))
  ([s separator limit]
   (check-string "split" 1 s)
   (check-string "split" 2 separator)
   (check "split" 3 :integer "an integer" limit)
   (let [parts (parts-of s separator (when (pos? limit) limit))]
     (if (and (zero? limit) (> (count parts) 1))
       (without-trailing-empty parts)
       parts))))

(defn replace
  "The string s with every occurrence of the string match replaced by replacement."
  [s match replacement]
  (check-string "replace" 1 s)
  (check-string "replace" 2 match)
  (check-string "replace" 3 replacement)
  (let [replaced (join replacement (parts-of s match nil))]
    ; An empty match is also found before the first character.
    (if (= match "") (str replacement replaced) replaced)))

(defn replace-first
  "The string s with the first occurrence of the string match replaced by replacement."
  [s match replacement]
  (check-string "replace-first" 1 s)
  (check-string "replace-first" 2 match)
  (check-string "replace-first" 3 replacement)
  (if-let [index (index-of s match)]
    (str (subs s 0 index) replacement (subs s (+ index (count match))))
    s))

(defn split-lines
  "The vector of the lines of s, ended by LF or CR LF, without the empty ones at the end."
  [s]
  (-> (check-string "split-lines" 1 s)
      (replace "\r\n" "\n")
      (split "\n")))

; Whitespace, which is that of the reader without the comma.

(def ^:private whitespace
  (into #{} (codepoints " \t\n\r\u000b\u000c")))

; The index of the first of the scalar values items before end that is not in the set removed, or
; end.
(defn- start-of-text [items end removed]
  (loop [start 0]
    (if (and (< start end) (contains? removed (nth items start)))
      (recur (inc start))
      start)))

; The index after the last of the scalar values items that is not in the set removed, or 0.
(defn- end-of-text [items removed]
  (loop [end (count items)]
    (if (and (pos? end) (contains? removed (nth items (dec end))))
      (recur (dec end))
      end)))

(defn trim
  "The string s without the whitespace at its start and at its end."
  [s]
  (let [items (codepoints (check-string "trim" 1 s))
        end (end-of-text items whitespace)]
    (subs s (start-of-text items end whitespace) end)))

(defn triml
  "The string s without the whitespace at its start."
  [s]
  (let [items (codepoints (check-string "triml" 1 s))]
    (subs s (start-of-text items (count items) whitespace))))

(defn trimr
  "The string s without the whitespace at its end."
  [s]
  (subs s 0 (end-of-text (codepoints (check-string "trimr" 1 s)) whitespace)))

(defn trim-newline
  "The string s without the LF and CR at its end."
  [s]
  (subs s 0 (end-of-text (codepoints (check-string "trim-newline" 1 s)) #{10 13})))

(defn blank?
  "Whether s is nil, empty or made of whitespace."
  [s]
  (or (nil? s)
      (zero? (end-of-text (codepoints (check-string "blank?" 1 s)) whitespace))))

; Case, of the ASCII letters only.

; The string s with offset added to its scalar values from low to high.
(defn- shifted [s low high offset]
  (from-codepoints (mapv (fn [x] (if (<= low x high) (+ x offset) x)) (codepoints s))))

(defn lower-case
  "The string s with its ASCII letters in lower case."
  [s]
  (shifted (check-string "lower-case" 1 s) 65 90 32))

(defn upper-case
  "The string s with its ASCII letters in upper case."
  [s]
  (shifted (check-string "upper-case" 1 s) 97 122 -32))

(defn capitalize
  "The string s with its first character in upper case and the others in lower case."
  [s]
  (if (= (check-string "capitalize" 1 s) "")
    ""
    (str (upper-case (subs s 0 1)) (lower-case (subs s 1)))))

; Order and search.

(defn reverse-string
  "The string of the characters of s in reverse order."
  [s]
  (reversed-text (codepoints (check-string "reverse-string" 1 s))))

(defn starts-with?
  "Whether the string s starts with the string part."
  [s part]
  (check-string "starts-with?" 1 s)
  (check-string "starts-with?" 2 part)
  (and (<= (count part) (count s))
       (= (subs s 0 (count part)) part)))

(defn ends-with?
  "Whether the string s ends with the string part."
  [s part]
  (check-string "ends-with?" 1 s)
  (check-string "ends-with?" 2 part)
  (and (<= (count part) (count s))
       (= (subs s (- (count s) (count part))) part)))

(defn includes?
  "Whether the string part is in the string s."
  [s part]
  (check-string "includes?" 1 s)
  (check-string "includes?" 2 part)
  (some? (index-of s part)))

(defn last-index-of
  "The index of the last occurrence of the string part in s that starts at or before from, by
  default the end of s, or nil."
  ([s part] (last-index-of s part (count (check-string "last-index-of" 1 s))))
  ([s part from]
   (check-string "last-index-of" 1 s)
   (check-string "last-index-of" 2 part)
   (check "last-index-of" 3 :integer "an integer" from)
   ; An occurrence that starts at i ends where one of the reversed part starts in the reversed s.
   (let [greatest (- (count s) (count part))]
     (when-not (or (neg? greatest) (neg? from))
       (when-let [index (index-of (reverse-string s)
                                  (reverse-string part)
                                  (max 0 (- greatest from)))]
         (- greatest index))))))
