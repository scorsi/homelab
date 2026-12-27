(ns content-addressed-store.cases
  "The box, store tool and paths shared by the scenarios of the store."
  (:require [sexp-lang.string :refer [ends-with? includes? last-index-of
                                     split split-lines starts-with?]]
            [sexp-lang.test :refer [is]]
            [test.scenario :as t]))

(def operation-timeout-ms 15000)

(defn- command [arguments]
  (assoc t/plain-fields :arguments arguments))

(defn box
  "Runs the box at the root. Returns the result and fails unless it exited with status 0."
  [e arguments]
  (t/succeeded (t/run e (command (into ["box/box"] arguments)) operation-timeout-ms)))

(defn together
  "Runs vectors of box verbs in one start; their arguments may be strings or integers.
  Returns the result and fails unless the box exited with status 0."
  [e verbs timeout]
  (let [arguments (apply concat (interpose [";"] (mapv (fn [verb] (mapv str verb)) verbs)))]
    (t/succeeded (t/run e (command (into ["box/box"] arguments)) timeout))))

(defn printed
  "Returns the requested stream of a result, asserting that it is available as text."
  [result stream]
  (let [text (get result stream)]
    (is (string? text) (str (name stream) " of the command is text that can be compared"))
    text))

(defn root
  "The absolute path of the environment root."
  [e]
  (first (split-lines (printed (box e ["root"]) :stdout))))

(defn- listing-line [line]
  (let [suffix (some (fn [word] (when (ends-with? line word) word))
                     [" absent" " directory" " other"])
        place (or (when suffix (- (count line) (count suffix)))
                  (last (sort (keep (fn [text] (last-index-of line text))
                                    [" file plain " " file executable "])))
                  (index-of line " link "))]
    (is (some? place) (str "a line of box list says what is there: " line))
    [(subs line 0 place) (subs line (inc place))]))

(defn listing
  "The lines of box list for the paths, each as [path kind]."
  [e paths]
  (mapv listing-line (split-lines (printed (box e (into ["list"] paths)) :stdout))))

(defn start-case
  "Makes a new directory of the given name and returns its absolute :root, :dir and :store paths.
  The store itself is not created."
  [e name]
  (is (and (not (contains? #{"" "." ".."} name)) (not (includes? name "/")))
      "the name of a case is one component of a path")
  (let [home (root e)
        dir (str home "/" name)]
    (is (= [[dir "absent"]] (listing e [dir])) (str "the case " name " is started once"))
    (box e ["mkdir" dir])
    {:root home :dir dir :store (str dir "/store")}))

(defn relative
  "The environment-relative path of an absolute path below the root."
  [c path]
  (let [prefix (str (get c :root) "/")]
    (is (starts-with? path prefix) (str path " is below the root of the environment"))
    (subs path (count prefix))))

(defn read-file
  "The file at the absolute path, as text."
  [e c path]
  (t/read-file e (relative c path) operation-timeout-ms))

(defn read-bytes
  "The file at the absolute path, as lowercase hexadecimal."
  [e c path]
  (t/read-bytes e (relative c path) operation-timeout-ms))

(defn program
  "The result of the program that the box started at the absolute name (without a suffix).
  Returns :stdout and :stderr, and :exit or :signal (the signal name); the other is nil."
  [e c name]
  (let [status (split (first (split-lines (read-file e c (str name ".status")))) " ")
        [how value] status]
    (is (and (= 2 (count status)) (contains? #{"exited" "signaled"} how))
        (str name ".status says how the program ended"))
    {:exit (when (= "exited" how) (parse-number value))
     :signal (when (= "signaled" how) value)
     :stdout (read-file e c (str name ".out"))
     :stderr (read-file e c (str name ".err"))}))

(defn store-command
  "The store tool's argument vector, with its absolute executable path."
  [c arguments]
  (into [(str (get c :root) "/store-tool/cas-test-tool")] arguments))

(defn store-tool
  "Runs the store tool at the root with an empty environment and no input. Returns its raw result."
  [e arguments]
  (t/run e (command (into ["store-tool/cas-test-tool"] arguments)) operation-timeout-ms))

(defn create-store
  "Creates the store of the case (layout 1, b3, none); returns its successful command result."
  [e c]
  (t/succeeded (store-tool e ["create" (get c :store) "1" "b3" "none"])))

(defn- reference [result]
  (let [lines (split-lines (printed (t/succeeded result) :stdout))]
    (is (= 1 (count lines)) "the store tool prints one reference")
    (first lines)))

(defn put-blob
  "Publishes the file into the store of the case and returns its typed reference."
  [e c file]
  (reference (store-tool e ["put-blob" (get c :store) file])))

(defn import
  "Imports the directory into the store of the case and returns its typed reference."
  [e c directory]
  (reference (store-tool e ["import" (get c :store) directory])))

(defn verify
  "Verifies the store in the given mode (check or quarantine); returns the raw result."
  [e c mode]
  (store-tool e ["verify" (get c :store) mode]))

(defn reference-id
  "The b3:HEX id of a typed reference."
  [ref]
  (let [fields (split ref "," -1)
        [kind size id] fields]
    (is (and (= 3 (count fields))
             (contains? #{"blob" "tree" "node"} kind)
             (not= "" size)
             (starts-with? id "b3:")
             (= 67 (count id)))
        (str "the store tool gives a typed reference: " ref))
    id))

(defn object-path
  "The absolute path of the object of a typed reference in the store of the case."
  [c ref]
  (let [id (reference-id ref)
        kind (first (split ref "," 2))]
    (str (get c :store) "/objects/" kind "/" (subs id 3 5) "/" id)))

(defn damage
  "Changes the last byte of the object of a typed reference, returning the damaged bytes in hex."
  [e c ref]
  (let [path (object-path c ref)
        bytes (read-bytes e c path)
        end (- (count bytes) 2)
        replacement (if (= "00" (subs bytes end)) "01" "00")
        damaged (str (subs bytes 0 end) replacement)]
    (together e [["mode" "0600" path] ["patch" path (quot end 2) replacement]]
              operation-timeout-ms)
    (is (= damaged (read-bytes e c path)) "damage changes just the last byte of the object")
    damaged))

(defn refused-with?
  "True if the tool exited with a nonzero status and its standard error contains the text."
  [result text]
  (let [status (get result :exit)]
    (and (some? status) (not= 0 status) (includes? (printed result :stderr) text))))

(defn quarantine-files
  "The absolute paths of the regular files in quarantine/ of the store."
  [e c]
  (let [directory (str (get c :store) "/quarantine")
        entries (listing e [directory])]
    (is (= [directory "directory"] (first entries))
        "the store has a quarantine directory")
    (vec (keep (fn [[path kind]] (when (starts-with? kind "file ") path))
               (rest entries)))))

(defn quarantined?
  "True if quarantine/ holds a regular file with exactly the supplied lowercase hexadecimal bytes."
  [e c bytes]
  (boolean (some (fn [path] (= bytes (read-bytes e c path))) (quarantine-files e c))))
