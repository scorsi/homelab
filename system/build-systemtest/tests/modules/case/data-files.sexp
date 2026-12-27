(ns build.case.data-files
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [ends-with? split split-lines]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def labels ["payload:fixture"])

(defn- configure [e c namespaces]
  (k/write-config-without-toolchains e c {:time-ms 60000 :memory-bytes 1073741824 :depth 10000
                                         :namespaces namespaces})
  (k/create-store e c)
  c)

(defn- payload-case [e]
  (let [c (k/start-case e "payload")
        dir (str (get c :ws) "/foundation/payload")
        header (str dir "/b/B.h")
        unchanged (str dir "/a/z")]
    (k/together e
                [["mkdir" (str dir "/a") (str dir "/b")]
                 ["write" (str dir "/build.sexp")
                  (str "(ns build {:project \"payload\" :product \"payload\"}\n"
                       "  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))\n"
                       "(deftarget fixture (files {:kind :data :role \"fixtures\" :srcs [\"a/z\" \"b/B.h\"]}))\n")]
                 ["write" unchanged "unchanged\n"]
                 ["write-bytes" header "4100ff0a"]
                 ["mode" "0700" header]]
                operation-timeout-ms)
    (assoc (configure e c :fixture) :header header :unchanged unchanged)))

(defn- success [row run]
  (is (= 0 (get run :exit)) (str row ": status 0: " (get run :stderr))))

(defn- payload-line [name role ref]
  (str "artifact " (pr-str name) " kind opaque \"files\" \"data\" role " (pr-str role)
       " abi absent executable 0 ref " ref))

(defn- modes [e paths]
  (mapv (fn [line] (split line " " 2))
        (split-lines (get (k/box e (into ["modes"] paths)) :stdout))))

(defn- no-execute-bits? [mode]
  ; An even octal permission digit does not set the execute bit.
  (let [digits (codepoints mode)
        even-digits (into #{} (codepoints "0246"))]
    (and (= 4 (count digits))
         (every? (fn [digit] (contains? even-digits digit)) (rest digits)))))

(defn- restored-payload [e c tag]
  (let [{:keys [run requests out]} (k/build e c tag [] labels operation-timeout-ms)
        dir (str out "/payload/fixture")
        files [(str dir "/B.h") (str dir "/z")]
        listed (k/listing e [dir])
        permissions (modes e files)]
    (success tag run)
    (is (= [] requests) (str tag ": no request"))
    (is (= (into [[dir "directory"]] (map (fn [file] [file "file"]) files))
           (mapv (fn [[path kind]] [path (first (split kind " " 2))]) listed))
        (str tag ": OUT/payload/fixture holds two entries, B.h and z, regular files"))
    (for [[source file] (map vector [(get c :header) (get c :unchanged)] files)]
      (is (k/same-bytes? e source file) (str tag ": each has the bytes of its source: " file)))
    (is (and (= files (mapv first permissions)) (every? (fn [[_ mode]] (no-execute-bits? mode)) permissions))
        (str tag ": neither has an execute bit"))))

(defn- payload-report [e c tag]
  (let [row (str tag ": artifacts")]
    (k/with-row row
      (fn []
        (let [{:keys [run requests report]} (k/artifacts e c (str tag "-artifacts") ["--consumer" "payload"]
                                                       labels operation-timeout-ms)]
          (success row run)
          (is (= [] requests) (str row ": no request"))
          (let [header (k/reference e (get c :header))
                unchanged (k/reference e (get c :unchanged))
                observed (k/report e report)]
            (is (= ["consumer \"payload\"" "targets 1" "target \"payload:fixture\" producer none" "artifacts 2"
                    (payload-line "B.h" "fixtures" header) "requirements 0"
                    (payload-line "z" "fixtures" unchanged) "requirements 0"]
                   observed)
                (str row ": B.h and z have their data metadata, requirements 0 and the references of their sources"))
            {:lines observed :header header}))))))

(deftest payload [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/with-row "cold: status 0; no request" (fn [] (payload-case e)))
          cold (step log "cold"
                 (k/with-row "cold: OUT/payload/fixture holds two entries"
                   (fn []
                     (restored-payload e c "cold")
                     (payload-report e c "cold"))))]
      (step log "warm"
        (k/with-row "warm: OUT/payload/fixture holds two entries" (fn [] (restored-payload e c "warm"))))
      (let [edited (step log "edited"
                     (k/with-row "edited: OUT/payload/fixture holds two entries"
                       (fn []
                         (k/box e ["patch" (get c :header) "0" "42"])
                         (restored-payload e c "edited")
                         (payload-report e c "edited"))))]
        (step log "one-reference"
          (let [before (get cold :lines)
                after (get edited :lines)]
            (is (= (nth before 6) (nth after 6)) "one-reference: the line of z is the same in both")
            ; Only the first artifact line may change; its metadata still comes from the same oracle.
            (is (and (not= (get cold :header) (get edited :header))
                     (= (assoc before 4 (payload-line "B.h" "fixtures" (get edited :header))) after))
                "one-reference: the line of B.h differs by its reference alone"))))
      (step log "control"
        (k/with-row "control: same-bytes? says no of the two sources"
          (fn []
            (is (not (k/same-bytes? e (get c :unchanged) (get c :header)))
                "control: same-bytes? says no of the two sources, a/z and b/B.h")
            (is (not (no-execute-bits? (second (first (modes e [(get c :header)])))))
                "control: the mode judge detects the source's execute bit"))))
      (step log "identity"
        (k/with-row "identity: the identity of payload:fixture is files 2"
          (fn []
            (let [{:keys [run summary]} (k/summarize e c "identity" (get c :ws) [] operation-timeout-ms)]
              (success "identity" run)
              (is (= "files 2" (get-in (k/summary e summary) [:targets "payload:fixture" :implementation]))
                  "identity: the identity of payload:fixture is files 2"))))))))

(defn- modules-report [e ws label project]
  (let [directory (str ws "/" project "/modules")
        files (sort
                (for [[path kind] (k/listing e [directory])
                      :let [name (last (split path "/"))]
                      :when (and (= "file" (first (split kind " " 2))) (ends-with? name ".sexp"))]
                  [name path]))]
    (is (seq files) (str "each target exports the modules of its project: found .sexp modules for " label))
    (into [(str "target " (pr-str label) " producer none") (str "artifacts " (count files))]
          (mapcat (fn [[name path]] [(payload-line name "modules" (k/reference e path)) "requirements 0"])
                  files))))

(deftest repository [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [row "the two exports are visible to build-cli"
          [{:keys [ws]} report]
          (step log "visible"
            (k/with-row row
              (fn []
                (let [c (configure e (assoc (k/start-case e "repository") :ws (str (k/root e) "/repo")) :workspace)
                      {:keys [run report requests]}
                      (k/artifacts e c "repository" ["--consumer" "build-cli"]
                                   ["sexp-lang:library-modules" "build-engine:vocabulary-modules"] operation-timeout-ms)]
                  (success row run)
                  (is (= [] requests) (str row ": no request"))
                  [c report]))))]
      (step log "modules"
        (k/with-row "each target exports the modules of its project, all of them and nothing else"
          (fn []
            (let [expected (vec (concat ["consumer \"build-cli\"" "targets 2"]
                                        (modules-report e ws "build-engine:vocabulary-modules" "system/build-engine")
                                        (modules-report e ws "sexp-lang:library-modules" "foundation/sexp-lang")))]
              (is (= expected (k/report e report))
                  "each target exports the modules of its project, all of them and nothing else"))))))))
