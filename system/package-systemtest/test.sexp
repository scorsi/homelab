(ns test
  (:require [test.core :refer [defscenario]]))

; Allow up to a minute for namespace setup, local copies and a few short commands on a loaded host.
(def soft-deadline-ms 60000)
; A few assertions and module loads need little CPU or depth; 64 MiB leaves room for captured
; streams, traces and both hexadecimal files.
(def evaluation-limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000})

(def process-fields
  {:runner "test-cli:runner"
   :backend "process"
   ; Allow five seconds to end started environments; there is no test-specific cancellation work.
   :grace-ms 5000
   :limits evaluation-limits
   ; Give the OCaml runtime 192 MiB beyond the 64 MiB evaluation budget.
   :runner-memory-bytes 268435456})

; The language library and package vocabulary for evaluating package declarations.
(def package-vocabulary ["sexp-lang" "package-manager"])

; The real engine evaluates the fixture builds with these additional namespaces.
(def build-vocabulary
  (conj package-vocabulary "build-engine" "build-rules-ocaml"))

(def case-tools
  [{:directory "packager" :target "package-cli:hlab-package"}
   {:directory "tool" :target "package-testkit:tool"}
   {:directory "box" :target "test-testkit:box"}
   {:directory "tracer" :target "test-testkit:tracer"}
   {:directory "store-tool" :target "content-addressed-store-testkit:tool"}])

(def declaration-contents
  (conj case-tools
        {:directory "repo" :request :workspace
         :projects (conj package-vocabulary "build-engine") :entries [] :fixtures []}))

(def packaged-contents
  (conj case-tools
        {:directory "repo" :request :workspace
         :projects build-vocabulary :entries [] :fixtures ["packaged"]}
        {:directory "repo" :request :toolchains}
        {:directory "engine" :packages ["build-cli:hlab-build"]
         :platform "x86_64-unknown-linux-gnu"}
        {:path "host-config" :request :build-config}))

; It builds nothing: the tool writes two files and the test reads four.
(defscenario vectors
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.vectors"
         :tests ["vectors"]
         :environments {"case" (conj case-tools {:directory "repo" :request :workspace
                                                :projects ["package-manager"] :entries [] :fixtures []})}))

; It builds nothing: the objects are written by the tool and the package manager refuses them.
(defscenario install-refusals
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.install-refusals"
         :tests ["judge" "invalid-node" "entry-bound" "missing-or-corrupt"]
         :environments {"case" case-tools}))

(defscenario tool
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.tool"
         :tests ["node" "candidate" "wrong-command-lines" "engine"]
         :environments {"case" (conj case-tools {:directory "repo" :request :workspace
                                                :projects [] :entries [] :fixtures ["tool"]})}))

(defscenario engine-handoff
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.engine-handoff"
         :tests ["protocol" "private-mode" "replaced-directory" "wrong-report" "absent-work"]
         :environments {"case" (conj case-tools {:directory "repo" :request :workspace
                                                :projects (conj package-vocabulary "build-cli")
                                                :entries [] :fixtures []})}))

(defscenario package-declarations
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.package-declarations"
         :tests ["macro-error" "own-mark" "reference-order" "refused-plan" "output"]
         :environments {"case" (conj case-tools {:directory "repo" :request :workspace
                                                :projects (conj package-vocabulary "build-engine" "build-cli")
                                                :entries [] :fixtures []})}))

(defscenario configuration
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.configuration"
         :tests ["missing" "malformed" "unreadable" "reordered"]
         :environments {"case" declaration-contents}))

(defscenario work-directory
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.work-directory"
         :tests ["protected" "first-option" "holds-all"]
         :environments {"case" (conj case-tools {:directory "repo" :request :workspace
                                                :projects package-vocabulary :entries [] :fixtures []})}))

(defscenario install
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms soft-deadline-ms
         :namespace "package.case.install"
         :tests ["modes" "empty-install" "existing" "output" "inside-store" "long-paths"]
         :environments {"case" declaration-contents}))

; Each test materializes a workspace and can cold-link two fixture programs.
(defscenario candidate
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms 300000
         :namespace "package.case.candidate"
         :tests ["first-candidate" "second-candidate" "flat" "vocabulary" "package-files" "refused-by-the-engine"]
         :environments {"case-engine" packaged-contents}))

(defscenario installed-pair
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms 240000
         :namespace "package.case.installed-pair"
         :tests ["root" "usage" "fixture-candidate"]
         :environments {"installed" (conj packaged-contents
                                         {:directory "installed" :packages ["package-cli:hlab-package"]
                                          :platform "x86_64-unknown-linux-gnu"})}))

; Each of the three matrices replays hundreds of calls under the tracer, one command per site.
; Parsing the traces and judging every replay also needs more processor time than a short case.
(defscenario install-faults
  (assoc process-fields
         :asked :with-workspace
         :soft-deadline-ms 600000
         :limits (assoc evaluation-limits :processor-ms 60000)
         :namespace "package.case.install-faults"
         :tests ["installation" "shared-directory" "candidate"]
         :environments {"case" (conj case-tools {:directory "repo" :request :workspace
                                                :projects package-vocabulary :entries [] :fixtures []})}))
