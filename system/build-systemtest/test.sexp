(ns test
  (:require [test.core :refer [defscenario]]))

; Allow up to a minute for namespace setup, local copies and two evaluations on a loaded host.
(def soft-deadline-ms 60000)
; A few assertions and module loads need little CPU or depth; 64 MiB leaves room for captured
; streams and both hexadecimal bundles, even at the operation's file-size bound.
(def evaluation-limits {:depth 512 :memory-bytes 67108864 :processor-ms 5000})

; The fields that every scenario of this file shares. A scenario states the others itself: when it
; is asked, its deadline, its namespace, its tests and its environments.
(def process-fields
  {:runner "test-cli:runner"
   :backend "process"
   ; There is no test-specific cancellation work; allow five seconds to end started environments.
   :grace-ms 5000
   :limits evaluation-limits
   ; Give the OCaml runtime 192 MiB beyond the 64 MiB evaluation budget.
   :runner-memory-bytes 268435456})

; The projects that a workspace needs to have its build files evaluated: the language library and
; the vocabulary of each rule backend.
(def vocabulary
  ["sexp-lang" "build-engine" "build-rules-c" "build-rules-ocaml" "build-rules-rust"])

; The same and the store: its targets built, or its build file read, in the workspace of the copy.
(def with-store (conj vocabulary "content-addressed-store"))

(defn copy
  "The content that places in directory these projects and these fixtures of the workspace of the
  request, each by its name, and nothing else."
  [directory projects fixtures]
  {:directory directory :request :workspace :projects projects :entries [] :fixtures fixtures})

(defn catalog-and-pins
  "The content that places in directory the toolchain declaration and the pins, for a build with the
  pinned toolchains."
  [directory]
  {:directory directory :request :toolchains})

(defscenario installed-evaluates
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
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
              :target "build-systemtest:sample-project" :artifact "farewell.txt"}]}))

(defscenario ordered-steps
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.ordered-steps"
    :tests ["ordered-steps"]
    :environments {}))

(defscenario fresh-environments
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.fresh-environments"
    :tests ["fresh-environments"]
    :environments {"box" [{:directory "state" :target "build-systemtest:fresh-state"}]}))

(def witness "build-testkit:witness")
(def moved-witness {:directory "moved bundle :;" :target witness})
(def inspector-target "build-testkit:inspector")
; Allow time for materializing two workspaces and for two cold builds under load.
(def distribution-deadline-ms 110000)

(defscenario distribution
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms distribution-deadline-ms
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
               (copy "ws-1" (conj with-store "build-testkit") [])
               (catalog-and-pins "ws-1")
               (copy "ws-2" (conj with-store "build-testkit") [])
               (catalog-and-pins "ws-2")
               {:path "config" :request :build-config}
               {:path "ws-1/system/distribution-field/build.sexp"
                :target "build-systemtest:distribution-field" :artifact "project.sexp"}
               {:path "ws-1/system/distribution-field/main.ml"
                :target "build-systemtest:distribution-field" :artifact "main.ml"}
               {:path "traces/README" :target "build-systemtest:traces" :artifact "README"}
               {:directory "tools" :target inspector-target}]}))

(defscenario witness-starts
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.distribution"
    :tests ["witness-starts"]
    :environments {"moved" [moved-witness]}))

(defscenario inspector
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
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
              ; Its specimens and the vectors of the engine: both are read, and nothing is built.
              (copy "checkout" ["build-testkit" "build-engine"] [])]}))

; What every scenario of docs/cases.md is given beside its copy of the workspace, which each states:
; the engine that the request built, the tools that stand where a shell would, and the configuration
; of the request.
(def case-contents
  [{:directory "built" :target "build-cli:hlab-build"}
   {:directory "box" :target "test-testkit:box"}
   {:directory "tools" :target inspector-target}
   {:directory "store-tool" :target "content-addressed-store-testkit:tool"}
   {:path "host-config" :request :build-config}])

; The catalog and the pins of the workspace of a case that builds with the pinned toolchains.
(def pinned (catalog-and-pins "repo"))

; Six plans and several inspections of short vectors, without invoking a toolchain.
(defscenario vectors
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.vectors"
    :tests ["plan" "encoder" "decoded"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary []))}))

; Asked with a configuration that hides the toolchains: two plans and one evaluation, without
; invoking a toolchain.
(defscenario hidden-runs
  (assoc process-fields
    :asked :by-name
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.hidden-runs"
    :tests ["hidden-runs"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary []))}))

; These five tests evaluate and summarize workspaces without compiling.
(defscenario summarize
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.summarize"
    :tests ["edits" "selected-build-file" "refusals" "bundle-exports" "repository"]
    :environments {"case" (conj case-contents (copy "repo" with-store ["crate-chain"]))}))

; It starts no compiler: the ordinary deadline leaves room for a copy of the workspace and three
; short commands of the engine.
(defscenario manifest-name
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.manifest-name"
    :tests ["manifest-name"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary []))}))

; It starts no compiler: a copy of the workspace and three evaluations of it.
(defscenario neighbours
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.neighbours"
    :tests ["neighbours"]
    :environments {"case" (conj case-contents (copy "repo" with-store []))}))

; It starts no compiler: three environments, each with four short commands of the engine.
(defscenario manifest-kind
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.manifest-kind"
    :tests ["symlink" "directory" "fifo"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

; It starts no compiler: a copy of the workspace and five short commands of the engine.
(defscenario nested
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.nested"
    :tests ["nested"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["nested"]))}))

; The deadline of a case that starts a compiler (docs/cases.md, "The deadline of a case"): a
; bound, not an estimate of each case. A case that starts none keeps soft-deadline-ms.
(def compiling-case-deadline-ms 240000)

; Builds the Rust chain and two native archives, and compiles the independent oracles.
(defscenario crate-chain
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.crate-chain"
    :tests ["chain" "conflict" "native-link-order"]
    :environments
    {"case" (conj case-contents (copy "repo" vocabulary ["crate-chain" "native-link-order"]))}))

; Only transitive-convention starts the stand-in: four cold compilations, then three more.
(defscenario affected-summary
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.affected-summary"
    :tests ["edits" "products" "implementation" "foreign" "invalid" "usage" "transitive-convention"]
    :environments
    {"case" (conj case-contents (copy "repo" vocabulary ["crate-chain" "producer"]))}))

; A copy of the workspace, then up to nine compilations by a cold compiler in one test.

(defscenario producer
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.producer"
    :tests ["producer"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

; Each test copies the workspace and makes one build of up to three compilations.

(defscenario failure
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.failure"
    :tests ["failing-tool" "signalled-tool"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["failing"]))}))

; They start no compiler: the ordinary deadline is far above the seconds that their tests take.
(defscenario limits
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.limits"
    :tests ["missing-limit" "time" "memory" "source-size"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary []))}))

(defscenario language
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.language"
    :tests ["prohibited" "glob-iteration" "reader-extension" "first-form" "missing-field"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary []))}))

(defscenario links
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.links"
    :tests ["refused" "allowed"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary []))}))

(defscenario store-create
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.store-create"
    :tests ["store-create"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

(defscenario crash
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.crash"
    :tests ["written" "synced" "renamed"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

; Three compilations that succeed, one of them by the test itself, each with cold compiler caches.
(defscenario test-stages
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.test-stages"
    :tests ["test-stages"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["test-stages"]))}))

; The contents of a case, with the tracer.
(def case-traced-contents
  (conj case-contents {:directory "tracer" :target "test-testkit:tracer"}))

(defscenario directory-listing-errors
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.directory-listing-errors"
    :tests ["directory-listing-errors"]
    :environments
    {"case-traced" (conj case-traced-contents (copy "repo" vocabulary ["producer"]))}))


; Allows a cold compile followed by the 78 refusal layouts, or two cold compiles beside the index.
(defscenario write-paths
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.write-paths"
    :tests ["refused" "order" "dangling" "beside"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

(defscenario index-size
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.index-size"
    :tests ["index-size"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

(defscenario live
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.live"
    :tests ["changed-during" "coverage-lost"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

; Each test compiles a Rust action, and the mapped edits also compile the writer.
(defscenario live-mmap
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.live-mmap"
    :tests ["driver" "source" "module" "manifest" "catalog" "bundle-replace" "bundle-mmap"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["mmap-write.rs"]))}))

; Each test compiles an action while its report pipe is full.
(defscenario blocked-report
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.blocked-report"
    :tests ["before" "report"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

; Compiles the fixture, including two builds that share a scratch directory in one test.
(defscenario scratch
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.scratch"
    :tests ["overlap" "recheck" "concurrent" "recovery" "symlink"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

; It starts no compiler: a copy of the workspace and ten short commands of the engine. Each resolves
; the graph of the whole copy: test-cli:runner, for which it asks, comes with the projects it links.
(defscenario consumers
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.consumers"
    :tests ["consumers"]
    :environments
    {"case" (conj case-contents
                  (copy "repo"
                        (conj with-store "test-cli" "test-engine" "test-runner"
                              "test-backend-process")
                        []))}))

; Allow time for the store archive to compile with the pinned Rust toolchain, then two lookups.
(defscenario store-layout
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms 90000
    :namespace "build.case.store-layout"
    :tests ["store-layout"]
    :environments {"case" (conj case-contents (copy "repo" with-store []) pinned)}))

; Use the compiling-case deadline for judging the traces and their controls.
; Allow more processor time because the judge's cost grows with the length of the root.
(defscenario evaluate-effects
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :limits (assoc evaluation-limits :processor-ms 60000)
    :namespace "build.case.evaluate-effects"
    :tests ["evaluate-effects"]
    :environments {"case-traced" (conj case-traced-contents (copy "repo" with-store []))}))

(defscenario reader-limits
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.reader-limits"
    :tests ["reader-limits"]
    :environments {"case-traced" (conj case-traced-contents (copy "repo" vocabulary []))}))

; The seven steps took 3.4 s in the runner. They build data and plan the Rust archive without
; compiling it; the ordinary deadline allows for a cold workspace copy and graph resolution.
(defscenario exports
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.exports"
    :tests ["exports"]
    :environments {"case" (conj case-contents (copy "repo" with-store []) pinned)}))

; The host build reached the evaluator test run after about 41 s, but the first scenario ran out
; of its 150 s command budget. Allow for the evaluator's corpus and long limit checks as well as
; both cold links, with 30 s beyond the build's own bound for environment setup and assertions.
(defscenario read-only-toolchains
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms 630000
    :namespace "build.case.read-only-toolchains"
    :tests ["read-only-toolchains"]
    :environments
    {"case" (conj case-contents
                  (copy "repo" (conj with-store "content-addressed-store-testkit") [])
                  pinned)}))

; The checker decodes the description and judges the original and eight changed inputs.
(defscenario describe
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :limits (assoc evaluation-limits :processor-ms 15000)
    :namespace "build.case.describe"
    :tests ["reference" "checker" "relocated" "refusals"]
    :environments {"case" (conj case-contents (copy "repo" (conj vocabulary "build-cli") []))}))

; The cold build, independent archive and test builds, and subsequent requests took 100.3 s
; in the runner. Keep the compiling deadline for the two cold test compilations and the oracle.
(defscenario store
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.store"
    :tests ["store"]
    :environments {"case" (conj case-contents (copy "repo" with-store []) pinned)}))

; An isolated cold caller build took 34.0 s. Allow the 180 s build bound for a loaded host,
; with time left for setup, the warm build and the two rule refusals.
(defscenario c-abi
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.c-abi"
    :tests ["c-abi"]
    :environments {"case" (conj case-contents (copy "repo" with-store []) pinned)}))

; One compiler start behind the stand-in.
(defscenario toolchain-scope
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.toolchain-scope"
    :tests ["toolchain-scope"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer" "toolchains"]))}))

; Three links of one Rust source and a C test, with the pinned toolchains.
(defscenario toolchains
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.toolchains"
    :tests ["toolchains"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["toolchains"]) pinned)}))

; Three compiler starts behind the stand-in, in watch and external-candidate.
(defscenario common-language
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.common-language"
    :tests ["config" "imports" "library-error" "catalog" "catalog-validation"
            "native" "targets" "watch" "external-candidate"]
    :environments
    {"case" (conj case-contents (copy "repo" vocabulary ["crate-chain" "producer"]))}))

; About twenty starts of the pinned OCaml compiler, on five small sources.
(defscenario ocaml-discovery
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.ocaml-discovery"
    :tests ["sources" "reports" "refused"]
    :environments
    {"case" (conj case-contents (copy "repo" vocabulary ["ocaml-discovery"]) pinned)}))

; About sixty starts of the pinned OCaml compiler, including six independent compilations.
(defscenario ocaml-compilation
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.ocaml-compilation"
    :tests ["witness" "native-cycle"]
    :environments
    {"case" (conj case-contents (copy "repo" vocabulary ["ocaml-discovery"]) pinned)}))

; Seven starts of the compiler behind the stand-in, on sources of a few lines.
(defscenario products
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.products"
    :tests ["selection" "refused"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["products"]))}))

; Every build is refused before execution; the other commands are plans.
(defscenario catalog-errors
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.catalog-errors"
    :tests ["refused" "platform"]
    :environments {"case" (conj case-contents (copy "repo" vocabulary ["producer"]))}))

; A cold witness build and one intentionally failing Rust compilation.
(defscenario artifacts
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.artifacts"
    :tests ["distribution" "consumer" "action-failure"]
    :environments
    {"case" (conj case-contents (copy "repo" (conj with-store "build-testkit") []) pinned)}))

(defscenario data-files
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms soft-deadline-ms
    :namespace "build.case.data-files"
    :tests ["payload" "repository"]
    :environments {"case" (conj case-contents (copy "repo" (conj with-store "build-cli") []))}))

; The pinned Rust store archive took about thirty seconds on its own. This scenario also starts
; the OCaml compiler and linker, independently reproduces the archives and links, and builds again
; after edits to the test input, the C header and the link declarations.
(defscenario ocaml-native
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms 300000
    :namespace "build.case.ocaml-native"
    :tests ["native" "wrap-symbols"]
    :environments {"case" (conj case-contents (copy "repo" with-store ["ocaml-native"]) pinned)}))

; A cold run took 80 s in the runner: 48 s to build both engine tests and 25 s to replay the
; boundary test with real compilers. Keep the compiling deadline for both cold links and the replay.
(defscenario boundary-real
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms compiling-case-deadline-ms
    :namespace "build.case.boundary-real"
    :tests ["boundary-real"]
    :environments
    {"case" (conj case-contents (copy "repo" with-store ["ocaml-discovery"]) pinned)}))

; The projects that the engine is and is built from: the subject of handoff, and no other product.
(def build-system
  ["build-cli" "build-engine" "build-rules-c" "build-rules-ocaml" "build-rules-rust"
   "content-addressed-store" "content-addressed-store-testkit" "sexp-lang"])

; Two cold generations, three warm builds and seven edits. Reading three summaries of the build
; system also needs a larger evaluation processor budget than the other cases.
(defscenario handoff
  (assoc process-fields
    :asked :with-workspace
    :soft-deadline-ms 1200000
    :limits (assoc evaluation-limits :processor-ms 120000)
    :namespace "build.case.handoff"
    :tests ["handoff"]
    :environments {"case" (conj case-contents (copy "repo" build-system ["handoff"]) pinned)}))
