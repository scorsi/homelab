(ns build.case.exports
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.string :refer [join last-index-of replace-first split split-lines starts-with?]]
            [sexp-lang.test :refer [deftest is testing]]
            [test.scenario :as t :refer [step]]))

(def header-label "content-addressed-store:header")
(def archive-label "content-addressed-store:archive")
(def consumer-label "header-consumer:main")
(def header-name "hlab-cas.h")

(def vocabulary-projects #{"build-engine" "build-rules-c" "build-rules-ocaml" "build-rules-rust"})

(def consumer-manifest
  (str "(ns build {:project \"header-consumer\" :product \"header-consumer\"}\n"
       "  (:require [build.core :refer [deftarget]] [build.rust :refer [rust-binary]]))\n"
       "(deftarget main\n"
       "  (rust-binary {:edition \"2024\" :features [] :cfgs [] :optimize \"0\"\n"
       "                :crate \"header_consumer\" :flags [] :root \"main.rs\" :srcs [\"main.rs\"]\n"
       "                :links [\"content-addressed-store:header\"] :output \"main\"}))\n"))

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- plan-directory [c tag]
  (str (get c :dir) "/" tag ".actions"))

(defn- plan [e c tag label]
  (k/engine e c ["plan" "--config" (get c :config) "--workspace" (get c :ws)
                 "--scratch" (get c :scratch) "--emit-actions" (plan-directory c tag) label]
            operation-timeout-ms))

(defn- same-file? [e left right]
  (= "same\n" (get (k/inspector e ["same" left right]) :stdout)))

(defn- blob-reference [e c path]
  (let [[[_ kind]] (k/listing e [path])
        prefix "file plain "
        hashed (t/succeeded
                 (t/run e (assoc t/plain-fields
                                 :arguments ["store-tool/cas-test-tool" "hash-blob"]
                                 :input (text e c path))
                        operation-timeout-ms))
        id (first (split-lines (get hashed :stdout)))]
    (is (starts-with? kind prefix) (str "the box lists the header's byte size: " kind))
    (str "blob," (subs kind (count prefix)) "," id)))

(defn- output-lines [build]
  (filterv (fn [line] (starts-with? line "output "))
           (split-lines (get-in build [:run :stdout]))))

(defn- output-line [ref]
  (str "output " header-label " " header-name " " ref))

(defn- header-build [e c tag]
  (k/build e c tag [] [header-label] k/build-timeout-ms))

(defn- restored-header [build]
  (str (get build :out) "/content-addressed-store/header/" header-name))

(defn- warm-build [e c]
  ; Keep the shell case's write barrier as well as comparing the tree after restoration.
  (testing "warm: STORE/objects, STORE/tmp and every directory below them lose their write bits"
    (let [store (get c :store)
          roots [(str store "/objects") (str store "/tmp")]
          read-modes (fn [] (get (k/box e (into ["modes"] roots)) :stdout))
          modes (for [line (split-lines (read-modes))
                      :let [separator (last-index-of line " ")]]
                  [(subs line 0 separator) (subs line (inc separator))])
          clear-write {"0" "0" "1" "1" "2" "0" "3" "1" "4" "4" "5" "5" "6" "4" "7" "5"}
          locked (for [[path mode] modes]
                   [path (str (subs mode 0 1)
                              (apply str (for [i (range 1 4)]
                                           (get clear-write (subs mode i (inc i))))))])]
      (try
        (k/together e (for [[path mode] locked] ["mode" mode path]) operation-timeout-ms)
        (is (= (apply str (for [[path mode] locked] (str path " " mode "\n"))) (read-modes))
            "the modes have no write bits before the build")
        (header-build e c "warm")
        (finally
          (k/together e (for [[path mode] modes] ["mode" mode path]) operation-timeout-ms))))))

(defn- expect-status [run status message]
  (is (= status (get run :exit)) (str message ": " (get run :stderr))))

(defn- replace-text [e c path before after]
  (let [original (text e c path)
        changed (replace-first original before after)]
    (is (not= original changed) (str path " contains " before))
    (k/box e ["write" path changed])))

(defn- isolate-consumer [e c]
  (let [prefix (str (get c :ws) "/system/")
        consumer (str prefix "header-consumer")]
    ; Leave the vocabulary discoverable, without the archived build product's own consumers.
    (for [[path _] (k/listing e [(str (get c :ws) "/system")])
          :when (starts-with? path prefix)
          :let [[project file & rest] (split (subs path (count prefix)) "/")]
          :when (and (= file "build.sexp") (empty? rest))]
      (if (contains? vocabulary-projects project)
        (k/box e ["write" path (str "(ns build {:project \"" project "\" :product \"build\"})\n")])
        (k/box e ["remove" path])))
    (k/box e ["mkdir" consumer])
    (k/box e ["write" (str consumer "/main.rs") "fn main() {}\n"])
    (k/box e ["write" (str consumer "/build.sexp") consumer-manifest])))

(defn- refuse-consumer [e c tag line message]
  (let [run (plan e c tag consumer-label)]
    (expect-status run 1 (str tag ": status 1"))
    (is (some (fn [candidate] (= line candidate)) (split-lines (get run :stderr)))
        (str message ": " line "; standard error: " (get run :stderr)))))

(deftest exports [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [c (k/pinned-toolchains e (k/start-case e "exports") ["rust"])
          config (get c :config)
          config-with-rust (str (get c :dir) "/config-with-rust")
          catalog (str (get c :ws) "/toolchains.sexp")
          saved-catalog (str (get c :dir) "/catalog")
          package (str (get c :ws) "/foundation/content-addressed-store")
          header (str package "/include/" header-name)
          manifest (str package "/build.sexp")
          ref (blob-reference e c header)
          object (k/object-path c ref)
          public "(deftarget ^{:export :public} header\n"
          private "(deftarget header\n"
          product "(deftarget ^{:export :product} header\n"]
      (k/create-store e c)
      (k/box e ["rename" catalog saved-catalog])
      (k/box e ["rename" config config-with-rust])
      (k/box e ["write" config
                (str (join "\n" (remove (fn [line] (starts-with? line "toolchain-root "))
                                       (split-lines (text e c config-with-rust))))
                     "\n")])
      (step log "header-plan"
        (let [run (plan e c "header-plan" header-label)
              actions (plan-directory c "header-plan")]
          (expect-status run 0 "header-plan: status 0: data needs no toolchain")
          (is (= [[actions "directory"]] (k/listing e [actions]))
              "header-plan: the directory of actions is empty")
          (is (not (k/present? e object))
              "header-plan: the object of H is not in the store: a plan publishes nothing")))
      (step log "header-build"
        (let [build (header-build e c "header-build")]
          (expect-status (get build :run) 0 "header-build: status 0")
          (is (= [] (get build :requests)) "header-build: no request")
          (is (same-file? e header (restored-header build))
              "header-build: the header restored with the bytes of H")
          (let [[[_ kind]] (k/listing e [object])]
            (is (starts-with? kind "file ") "header-build: its object is in the store"))
          (is (= [(output-line ref)] (output-lines build))
              "header-build: the reference of its output line is blob, the size of H and the hash that the test tool gives its bytes")))
      (step log "warm"
        (k/keep-tree e (get c :store))
        (let [build (warm-build e c)]
          (expect-status (get build :run) 0 "warm: status 0")
          (is (same-file? e header (restored-header build)) "warm: the same bytes")
          (is (k/kept? e (get c :store))
              "warm: the store is the same tree: a restoration publishes nothing")))
      (step log "edited"
        (k/box e ["rename" saved-catalog catalog])
        (k/box e ["replace" config-with-rust config])
        (let [before (plan e c "archive-before" archive-label)
              _ (is (= 0 (get before :exit))
                    (str "edited: the archive plan before the header edit: status 0: " (get before :stderr)))
              key (k/key-of before "action" archive-label "compile")]
          (is (some? key) "edited: the archive plan has a compilation key")
          (replace-text e c header "\n#define HLAB_CAS_ABI_VERSION 5u\n"
                        "\n#define HLAB_CAS_ABI_VERSION 6u\n")
          (let [build (header-build e c "edited")
                edited-ref (blob-reference e c header)]
            (expect-status (get build :run) 0 "edited: status 0")
            (is (= [] (get build :requests)) "edited: no request")
            (is (same-file? e header (restored-header build)) "edited: the new bytes")
            (is (and (not= ref edited-ref) (= [(output-line edited-ref)] (output-lines build)))
                "edited: another reference"))
          (let [after (plan e c "archive-after" archive-label)
                action "/content-addressed-store/archive/compile.action"]
            (is (= 0 (get after :exit))
                (str "edited: the archive plan after the header edit: status 0: " (get after :stderr)))
            (is (= key (k/key-of after "action" archive-label "compile"))
                "edited: the same key: a header is no input of the archive")
            (is (same-file? e (str (plan-directory c "archive-before") action)
                               (str (plan-directory c "archive-after") action))
                "edited: compile.action with the same bytes: a header is no input of the archive"))))
      (step log "kind"
        (isolate-consumer e c)
        (refuse-consumer e c "kind"
          "error graph header-consumer:main: (bin) cannot link content-addressed-store:header: incompatible artifact hlab-cas.h"
          "kind: the export was reached"))
      (step log "not-exported"
        (replace-text e c manifest public private)
        (refuse-consumer e c "not-exported"
          "error graph header-consumer:main: dependency content-addressed-store:header is not exported"
          "not-exported"))
      (step log "product-only"
        (replace-text e c manifest private product)
        (refuse-consumer e c "product-only"
          "error graph header-consumer:main: dependency content-addressed-store:header has product visibility (content-addressed-store, not header-consumer)"
          "product-only")))))
