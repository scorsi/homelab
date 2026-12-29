(ns test
  (:require [test.core :refer [defscenario]]))

(def runner "test-cli:runner")
(def backend "process")
; Allow up to a minute for namespace setup, local copies and a few short commands on a loaded host.
(def soft-deadline-ms 60000)
; There is no test-specific cancellation work; allow five seconds to end started environments.
(def grace-ms 5000)
; A few assertions and module loads need little CPU or depth; 64 MiB leaves room for captured
; streams, traces and both hexadecimal files.
(def evaluation-limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000})
; Give the OCaml runtime 192 MiB beyond the 64 MiB evaluation budget.
(def runner-memory-bytes 268435456)

; The files of the root that every scenario had, and the layers. The seed is in none: the toolchain
; declaration and the pins have a content of their own.
(def workspace-entries
  [".gitignore" "AGENTS.md" "ORCHESTRATION.md" "README.md" "foundation" "system" "third-party"])

; What every scenario of groups 1 and 2 of docs/cases.md is given: the command under test, the
; tools that judge it and the workspace of the request.
(def case-environments
  {"case" [{:directory "packager" :target "package-cli:hlab-package"}
           {:directory "tool" :target "package-testkit:tool"}
           {:directory "box" :target "test-testkit:box"}
           {:directory "tracer" :target "test-testkit:tracer"}
           {:directory "store-tool" :target "content-addressed-store-testkit:tool"}
           {:directory "repo" :request :workspace
            :projects [] :entries workspace-entries :fixtures []}
           {:directory "repo" :request :toolchains}]})

(def case-engine-environments
  {"case-engine" (conj (get case-environments "case")
                       {:directory "engine" :packages ["build-cli:hlab-build"]
                        :platform "x86_64-unknown-linux-gnu"}
                       {:path "host-config" :request :build-config})})

(def installed-environments
  {"installed" (conj (get case-engine-environments "case-engine")
                     {:directory "installed" :packages ["package-cli:hlab-package"]
                      :platform "x86_64-unknown-linux-gnu"})})

; It builds nothing: the tool writes two files and the test reads four.
(defscenario vectors
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.vectors"
   :tests ["vectors"]
   :environments case-environments})

; It builds nothing: the objects are written by the tool and the package manager refuses them.
(defscenario install-refusals
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.install-refusals"
   :tests ["judge" "invalid-node" "entry-bound" "missing-or-corrupt"]
   :environments case-environments})

(defscenario tool
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.tool"
   :tests ["node" "candidate" "wrong-command-lines" "engine"]
   :environments (update case-environments "case" conj
                         {:directory "fixtures" :target "package-systemtest:tool-fixtures"})})

(defscenario engine-handoff
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.engine-handoff"
   :tests ["protocol" "private-mode" "replaced-directory" "wrong-report" "absent-work"]
   :environments case-environments})

(defscenario package-declarations
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.package-declarations"
   :tests ["macro-error" "own-mark" "reference-order" "refused-plan" "output"]
   :environments case-environments})

(defscenario configuration
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.configuration"
   :tests ["missing" "malformed" "unreadable" "reordered"]
   :environments case-environments})

(defscenario work-directory
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.work-directory"
   :tests ["protected" "first-option" "holds-all"]
   :environments case-environments})

(defscenario install
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.install"
   :tests ["modes" "empty-install" "existing" "output" "inside-store" "long-paths"]
   :environments case-environments})

; Each test materializes a workspace and can cold-link two fixture programs.
(defscenario candidate
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms 300000
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.candidate"
   :tests ["first-candidate" "second-candidate" "flat" "vocabulary" "package-files" "refused-by-the-engine"]
   :environments case-engine-environments})

(defscenario installed-pair
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms 240000
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.installed-pair"
   :tests ["root" "usage" "fixture-candidate"]
   :environments installed-environments})

; Each of the three matrices replays hundreds of calls under the tracer, one command per site.
; Parsing the traces and judging every replay also needs more processor time than a short case.
(defscenario install-faults
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms 600000
   :grace-ms grace-ms
   :limits (assoc evaluation-limits :processor-ms 60000)
   :runner-memory-bytes runner-memory-bytes
   :namespace "package.case.install-faults"
   :tests ["installation" "shared-directory" "candidate"]
   :environments case-environments})
