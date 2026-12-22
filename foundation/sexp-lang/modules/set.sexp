(ns sexp-lang.set
  "Functions on sets, and two on maps. nil is an empty set and an empty map."
  {:export :public})

(defn- type-error [function n what x]
  (error :type
         (str function ": argument " n ": expected " what ", got " (subs (pr-str (type x)) 1))
         nil))

; The vector of the arguments of a function, which are sets, each nil replaced by an empty set.
(defn- sets-of [function args]
  (vec (map-indexed (fn [index x]
                      (cond
                        (nil? x) #{}
                        (set? x) x
                        :else (throw (type-error function (inc index) "a set or nil" x))))
                    args)))

(defn- check-map [function n x]
  (if (or (nil? x) (map? x))
    x
    (throw (type-error function n "a map or nil" x))))

(defn union
  "The set of the items of every set."
  [& sets]
  (reduce (fn [a b] (if (< (count a) (count b)) (into b a) (into a b)))
          #{}
          (sets-of "union" sets)))

(defn intersection
  "The set of the items of the first set that are in every other."
  [set & sets]
  (let [[set & sets] (sets-of "intersection" (cons set sets))]
    (reduce (fn [a b]
              (let [[small large] (if (< (count b) (count a)) [b a] [a b])]
                (reduce (fn [acc x] (if (contains? large x) acc (disj acc x))) small small)))
            set
            sets)))

(defn difference
  "The set of the items of the first set that are in no other."
  [set & sets]
  (let [[set & sets] (sets-of "difference" (cons set sets))]
    (reduce (fn [a b]
              (if (< (count a) (count b))
                (reduce (fn [acc x] (if (contains? b x) (disj acc x) acc)) a a)
                (reduce disj a b)))
            set
            sets)))

(defn subset?
  "Whether every item of the set a is in the set b."
  [a b]
  (let [[a b] (sets-of "subset?" [a b])]
    (and (<= (count a) (count b))
         (every? (fn [x] (contains? b x)) a))))

(defn superset?
  "Whether every item of the set b is in the set a."
  [a b]
  (let [[a b] (sets-of "superset?" [a b])]
    (and (>= (count a) (count b))
         (every? (fn [x] (contains? a x)) b))))

(defn select
  "The set of the items of the set xs of which pred is true."
  [pred xs]
  (when-not (or (nil? xs) (set? xs))
    (throw (type-error "select" 2 "a set or nil" xs)))
  (reduce (fn [acc x] (if (pred x) acc (disj acc x))) (or xs #{}) xs))

(defn rename-keys
  "The map m with each key of the map renames that it has replaced by the value of that key there."
  [m renames]
  (let [m (or (check-map "rename-keys" 1 m) {})]
    (check-map "rename-keys" 2 renames)
    (reduce-kv (fn [acc old new]
                 (if (contains? m old)
                   (assoc acc new (get m old))
                   acc))
               (apply dissoc m (keys renames))
               renames)))

(defn map-invert
  "The map from the values of m to their keys; of the keys of equal values, the last one."
  [m]
  (reduce-kv (fn [acc k v] (assoc acc v k)) {} (check-map "map-invert" 1 m)))
