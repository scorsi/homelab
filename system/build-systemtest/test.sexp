(ns test
  (:require [test.core :refer [defscenario]]))

(def runner "test-cli:runner")
(def backend "process")
; Allow up to a minute for namespace setup, local copies and two evaluations on a loaded host.
(def soft-deadline-ms 60000)
; There is no test-specific cancellation work; allow five seconds to end started environments.
(def grace-ms 5000)
; A few assertions and module loads need little CPU or depth; 64 MiB leaves room for captured
; streams and both hexadecimal bundles, even at the operation's file-size bound.
(def evaluation-limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000})
; Give the OCaml runtime 192 MiB beyond the 64 MiB evaluation budget.
(def runner-memory-bytes 268435456)

; The files of the root that every scenario had, and the layers. The seed is in none: the toolchain
; declaration and the pins have a content of their own.
(def workspace-entries
  [".gitignore" "AGENTS.md" "ORCHESTRATION.md" "README.md" "foundation" "system" "third-party"])

(defscenario installed-evaluates
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.installed-evaluates"
   :tests ["installed-evaluates"]
   :environments
   {"host" [{:directory "installed" :packages ["build-cli:hlab-build"]
             :platform "x86_64-unknown-linux-gnu"}
            {:directory "built" :target "build-cli:hlab-build"}
            {:path "config" :target "build-systemtest:evaluation-config" :artifact "config"}
            {:directory "workspace/foundation/sexp-lang/modules" :target "sexp-lang:library-modules"}
            {:directory "workspace/system/build-engine/modules" :target "build-engine:vocabulary-modules"}
            {:path "workspace/foundation/sexp-lang/build.sexp"
             :target "build-systemtest:language-project" :artifact "project.sexp"}
            {:path "workspace/system/build-engine/build.sexp"
             :target "build-systemtest:engine-project" :artifact "project.sexp"}
            {:path "workspace/system/sample/build.sexp"
             :target "build-systemtest:sample-project" :artifact "project.sexp"}
            {:path "workspace/system/sample/greeting.txt"
             :target "build-systemtest:sample-project" :artifact "greeting.txt"}
            {:path "workspace/system/sample/farewell.txt"
             :target "build-systemtest:sample-project" :artifact "farewell.txt"}]}})

(defscenario ordered-steps
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.ordered-steps"
   :tests ["ordered-steps"]
   :environments {}})

(defscenario fresh-environments
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.fresh-environments"
   :tests ["fresh-environments"]
   :environments {"box" [{:directory "state" :target "build-systemtest:fresh-state"}]}})

(def witness "build-testkit:witness")
(def moved-witness {:directory "moved bundle :;" :target witness})
(def inspector-target "build-testkit:inspector")
; Allow time for materializing two workspaces and for two cold builds under load.
(def distribution-deadline-ms 110000)

(defscenario distribution
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms distribution-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.distribution"
   :tests ["distribution" "distribution-builds"]
   :environments
   {"moved" [moved-witness
             {:path "apart-c/libc.so.6" :target witness :artifact "libc.so.6"}
             {:path "apart-m/libm.so.6" :target witness :artifact "libm.so.6"}]
    "incomplete" [{:path "bundle/witness" :target witness :artifact "witness"}
                  {:path "bundle/witness-real" :target witness :artifact "witness-real"}
                  {:path "bundle/ld-linux-x86-64.so.2" :target witness :artifact "ld-linux-x86-64.so.2"}
                  {:path "bundle/libc.so.6" :target witness :artifact "libc.so.6"}]
    "builds" [{:directory "installed" :packages ["build-cli:hlab-build"]
               :platform "x86_64-unknown-linux-gnu"}
              {:directory "ws-1" :request :workspace
               :projects [] :entries workspace-entries :fixtures []}
              {:directory "ws-1" :request :toolchains}
              {:directory "ws-2" :request :workspace
               :projects [] :entries workspace-entries :fixtures []}
              {:directory "ws-2" :request :toolchains}
              {:path "config" :request :build-config}
              {:path "ws-1/system/distribution-field/build.sexp"
               :target "build-systemtest:distribution-field" :artifact "project.sexp"}
              {:path "ws-1/system/distribution-field/main.ml"
               :target "build-systemtest:distribution-field" :artifact "main.ml"}
              {:path "traces/README" :target "build-systemtest:traces" :artifact "README"}
              {:directory "tools" :target inspector-target}]}})

(defscenario witness-starts
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.distribution"
   :tests ["witness-starts"]
   :environments {"moved" [moved-witness]}})

(defscenario inspector
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.inspector-checks"
   :tests ["inspector-same" "inspector-elf" "inspector-elf-version"
           "inspector-elf-section-offset" "inspector-elf-load-range"
           "inspector-elf-symbol-range" "inspector-index-entry" "inspector-data"
           "inspector-definitions" "inspector-action" "inspector-reencode-action"
           "inspector-vectors" "inspector-find" "inspector-summary" "inspector-bundle"
           "inspector-report"]
   :environments
   {"probe" [{:directory "tools" :target inspector-target}
             {:directory "index-entry" :target "build-systemtest:inspector-index-entries"}
             {:directory "data" :target "build-systemtest:inspector-data-inputs"}
             {:directory "definitions" :target "build-systemtest:inspector-definitions-inputs"}
             {:directory "action" :target "build-systemtest:inspector-action-inputs"}
             {:directory "summary" :target "build-systemtest:inspector-summary-inputs"}
             {:directory "bundle" :target "build-systemtest:inspector-bundle-inputs"}
             {:directory "report" :target "build-systemtest:inspector-report-inputs"}
             {:directory "tracer" :target "test-testkit:tracer"}
             {:directory "store-tool" :target "content-addressed-store-testkit:tool"}
             {:directory "checkout" :request :workspace
              :projects [] :entries workspace-entries :fixtures []}
             {:directory "checkout" :request :toolchains}]}})

; What every scenario of docs/cases.md is given: the engine that the request built, the tools that
; stand where a shell would, the workspace and the configuration of the request.
(def case-environments
  {"case" [{:directory "built" :target "build-cli:hlab-build"}
           {:directory "box" :target "test-testkit:box"}
           {:directory "tools" :target inspector-target}
           {:directory "store-tool" :target "content-addressed-store-testkit:tool"}
           {:directory "repo" :request :workspace
            :projects [] :entries workspace-entries :fixtures []}
           {:directory "repo" :request :toolchains}
           {:path "host-config" :request :build-config}]})

; Six plans and several inspections of short vectors, without invoking a toolchain.
(defscenario vectors
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.vectors"
   :tests ["plan" "encoder" "decoded"]
   :environments case-environments})

; Asked with a configuration that hides the toolchains: two plans and one evaluation, without
; invoking a toolchain.
(defscenario hidden-runs
  {:asked :by-name
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.hidden-runs"
   :tests ["hidden-runs"]
   :environments case-environments})

; These five tests evaluate and summarize workspaces without compiling.
(defscenario summarize
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.summarize"
   :tests ["edits" "selected-build-file" "refusals" "bundle-exports" "repository"]
   :environments case-environments})

; It starts no compiler: the ordinary deadline leaves room for a copy of the workspace and three
; short commands of the engine.
(defscenario manifest-name
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.manifest-name"
   :tests ["manifest-name"]
   :environments case-environments})

; It starts no compiler: a copy of the workspace and three evaluations of it.
(defscenario neighbours
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.neighbours"
   :tests ["neighbours"]
   :environments case-environments})

; It starts no compiler: three environments, each with four short commands of the engine.
(defscenario manifest-kind
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.manifest-kind"
   :tests ["symlink" "directory" "fifo"]
   :environments case-environments})

; It starts no compiler: a copy of the workspace and five short commands of the engine.
(defscenario nested
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.nested"
   :tests ["nested"]
   :environments case-environments})

; The deadline of a case that starts a compiler (docs/cases.md, "The deadline of a case"): a
; bound, not an estimate of each case. A case that starts none keeps soft-deadline-ms.
(def compiling-case-deadline-ms 240000)

; Builds the Rust chain and two native archives, and compiles the independent oracles.
(defscenario crate-chain
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.crate-chain"
   :tests ["chain" "conflict" "native-link-order"]
   :environments case-environments})

; Only transitive-convention starts the stand-in: four cold compilations, then three more.
(defscenario affected-summary
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.affected-summary"
   :tests ["edits" "products" "implementation" "foreign" "invalid" "usage" "transitive-convention"]
   :environments case-environments})

; A copy of the workspace, then up to nine compilations by a cold compiler in one test.

(defscenario producer
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.producer"
   :tests ["producer"]
   :environments case-environments})

; Each test copies the workspace and makes one build of up to three compilations.

(defscenario failure
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.failure"
   :tests ["failing-tool" "signalled-tool"]
   :environments case-environments})

; They start no compiler: the ordinary deadline is far above the seconds that their tests take.
(defscenario limits
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.limits"
   :tests ["missing-limit" "time" "memory" "source-size"]
   :environments case-environments})

(defscenario language
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.language"
   :tests ["prohibited" "glob-iteration" "reader-extension" "first-form" "missing-field"]
   :environments case-environments})

(defscenario links
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.links"
   :tests ["refused" "allowed"]
   :environments case-environments})

(defscenario store-create
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.store-create"
   :tests ["store-create"]
   :environments case-environments})

(defscenario crash
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.crash"
   :tests ["written" "synced" "renamed"]
   :environments case-environments})

; Three compilations that succeed, one of them by the test itself, each with cold compiler caches.
(defscenario test-stages
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.test-stages"
   :tests ["test-stages"]
   :environments case-environments})

; The environment case, with the tracer.
(def case-traced-environments
  {"case-traced" (conj (get case-environments "case")
                       {:directory "tracer" :target "test-testkit:tracer"})})

(defscenario directory-listing-errors
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.directory-listing-errors"
   :tests ["directory-listing-errors"]
   :environments case-traced-environments})


; Allows a cold compile followed by the 78 refusal layouts, or two cold compiles beside the index.
(defscenario write-paths
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.write-paths"
   :tests ["refused" "order" "dangling" "beside"]
   :environments case-environments})

(defscenario index-size
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.index-size"
   :tests ["index-size"]
   :environments case-environments})

(defscenario live
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.live"
   :tests ["changed-during" "coverage-lost"]
    :environments case-environments})

; Each test compiles a Rust action, and the mapped edits also compile the writer.
(defscenario live-mmap
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.live-mmap"
   :tests ["driver" "source" "module" "manifest" "catalog" "bundle-replace" "bundle-mmap"]
   :environments case-environments})

; Each test compiles an action while its report pipe is full.
(defscenario blocked-report
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.blocked-report"
   :tests ["before" "report"]
   :environments case-environments})

; Compiles the fixture, including two builds that share a scratch directory in one test.
(defscenario scratch
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.scratch"
   :tests ["overlap" "recheck" "concurrent" "recovery" "symlink"]
   :environments case-environments})

; It starts no compiler: a copy of the workspace and ten short commands of the engine.
(defscenario consumers
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.consumers"
   :tests ["consumers"]
   :environments case-environments})

; Allow time for the store archive to compile with the pinned Rust toolchain, then two lookups.
(defscenario store-layout
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms 90000
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.store-layout"
   :tests ["store-layout"]
   :environments case-environments})

; Use the compiling-case deadline for judging the traces and their controls.
; Allow more processor time because the judge's cost grows with the length of the root.
(defscenario evaluate-effects
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits (assoc evaluation-limits :processor-ms 60000)
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.evaluate-effects"
   :tests ["evaluate-effects"]
   :environments case-traced-environments})

(defscenario reader-limits
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.reader-limits"
   :tests ["reader-limits"]
   :environments case-traced-environments})

; The seven steps took 3.4 s in the runner. They build data and plan the Rust archive without
; compiling it; the ordinary deadline allows for a cold workspace copy and graph resolution.
(defscenario exports
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.exports"
   :tests ["exports"]
   :environments case-environments})

; The host build reached the evaluator test run after about 41 s, but the first scenario ran out
; of its 150 s command budget. Allow for the evaluator's corpus and long limit checks as well as
; both cold links, with 30 s beyond the build's own bound for environment setup and assertions.
(defscenario read-only-toolchains
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms 630000
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.read-only-toolchains"
   :tests ["read-only-toolchains"]
   :environments case-environments})

; The checker decodes the description and judges the original and eight changed inputs.
(defscenario describe
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits (assoc evaluation-limits :processor-ms 15000)
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.describe"
   :tests ["reference" "checker" "relocated" "refusals"]
    :environments case-environments})

; The cold build, independent archive and test builds, and subsequent requests took 100.3 s
; in the runner. Keep the compiling deadline for the two cold test compilations and the oracle.
(defscenario store
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.store"
   :tests ["store"]
   :environments case-environments})

; An isolated cold caller build took 34.0 s. Allow the 180 s build bound for a loaded host,
; with time left for setup, the warm build and the two rule refusals.
(defscenario c-abi
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.c-abi"
   :tests ["c-abi"]
   :environments case-environments})

; One compiler start behind the stand-in.
(defscenario toolchain-scope
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.toolchain-scope"
   :tests ["toolchain-scope"]
   :environments case-environments})

; Three links of one Rust source and a C test, with the pinned toolchains.
(defscenario toolchains
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.toolchains"
   :tests ["toolchains"]
   :environments case-environments})

; Three compiler starts behind the stand-in, in watch and external-candidate.
(defscenario common-language
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.common-language"
   :tests ["config" "imports" "library-error" "catalog" "catalog-validation"
           "native" "targets" "watch" "external-candidate"]
   :environments case-environments})

; About twenty starts of the pinned OCaml compiler, on five small sources.
(defscenario ocaml-discovery
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.ocaml-discovery"
   :tests ["sources" "reports" "refused"]
   :environments case-environments})

; About sixty starts of the pinned OCaml compiler, including six independent compilations.
(defscenario ocaml-compilation
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.ocaml-compilation"
   :tests ["witness" "native-cycle"]
   :environments case-environments})

; Seven starts of the compiler behind the stand-in, on sources of a few lines.
(defscenario products
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.products"
   :tests ["selection" "refused"]
   :environments case-environments})

; Every build is refused before execution; the other commands are plans.
(defscenario catalog-errors
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.catalog-errors"
   :tests ["refused" "platform"]
   :environments case-environments})

; A cold witness build and one intentionally failing Rust compilation.
(defscenario artifacts
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.artifacts"
   :tests ["distribution" "consumer" "action-failure"]
   :environments case-environments})

(defscenario data-files
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms soft-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.data-files"
   :tests ["payload" "repository"]
   :environments case-environments})

; The pinned Rust store archive took about thirty seconds on its own. This scenario also starts
; the OCaml compiler and linker, independently reproduces the archives and links, and builds again
; after edits to the test input, the C header and the link declarations.
(defscenario ocaml-native
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms 300000
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.ocaml-native"
   :tests ["native" "wrap-symbols"]
   :environments case-environments})

; A cold run took 80 s in the runner: 48 s to build both engine tests and 25 s to replay the
; boundary test with real compilers. Keep the compiling deadline for both cold links and the replay.
(defscenario boundary-real
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms compiling-case-deadline-ms
   :grace-ms grace-ms
   :limits evaluation-limits
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.boundary-real"
   :tests ["boundary-real"]
   :environments case-environments})

; Two cold generations, three warm builds and seven edits. Reading three repository summaries
; also needs a larger evaluation processor budget than the other cases.
(defscenario handoff
  {:asked :with-workspace
   :runner runner
   :backend backend
   :soft-deadline-ms 1200000
   :grace-ms grace-ms
   :limits (assoc evaluation-limits :processor-ms 120000)
   :runner-memory-bytes runner-memory-bytes
   :namespace "build.case.handoff"
   :tests ["handoff"]
   :environments case-environments})
