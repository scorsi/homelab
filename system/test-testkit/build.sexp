(ns build
  {:project "test-testkit" :product "test"}
  (:require [build.c :refer [strict-flags]]
            [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-binary ocaml-library ocaml-test compile-flags test-fields]]))

; This project is an outside of the test product: its targets link this project alone, and their
; sources are under this project alone (README.md, "What it may link, and what it may not").

(def toolchain-libraries ["unix"])

; Every C stub of the project is here: an OCaml executable has none of its own.
(deftarget trace-library
  (ocaml-library
    {:archive "test_trace"
     :srcs [(glob "src/trace/*.ml") (glob "src/trace/*.mli")]
     :flags compile-flags
     :c-stubs [(glob "src/**/*_stubs.c")]
     :c-flags strict-flags
     :stdlib-libraries toolchain-libraries
     :links []}))

(deftarget ^{:export :public} tracer
  (ocaml-binary
    {:output "tracer"
     :distribution :relocatable
     :srcs ["src/tracer.ml"]
     :flags compile-flags
     :links [trace-library]
     :stdlib-libraries toolchain-libraries
     :c-link-flags []}))

(deftarget ^{:export :public} box
  (ocaml-binary
    {:output "box"
     :distribution :relocatable
     :srcs ["src/box.ml"
            "src/box/box_call.ml" "src/box/box_call.mli"
            "src/box/box_files.ml" "src/box/box_files.mli"
            "src/box/box_look.ml" "src/box/box_look.mli"
            "src/box/box_plan.ml" "src/box/box_plan.mli"
            "src/box/box_main.ml" "src/box/box_main.mli"
            "src/box/box_process.ml" "src/box/box_process.mli"
            "src/box/box_programs.ml" "src/box/box_programs.mli"]
     :flags compile-flags
     :links [trace-library]
     :stdlib-libraries toolchain-libraries
     :c-link-flags []}))

(deftarget checks
  (ocaml-binary
    {:output "checks"
     :distribution :relocatable
     :srcs ["src/checks.ml" "src/suite.ml" "src/suite.mli"
            (glob "src/sites/*.ml") (glob "src/sites/*.mli")
            (glob "src/formats/*.ml") (glob "src/formats/*.mli")
            (glob "src/host/*.ml") (glob "src/host/*.mli")
            (glob "src/supervision/*.ml") (glob "src/supervision/*.mli")
            (glob "src/passes/*.ml") (glob "src/passes/*.mli")
            (glob "src/isolation/*.ml") (glob "src/isolation/*.mli")
            (glob "src/runner/*.ml") (glob "src/runner/*.mli")
            (glob "src/small/*.ml") (glob "src/small/*.mli")
            (glob "src/acceptance/*.ml") (glob "src/acceptance/*.mli")
            (glob "src/vectors/*.ml") (glob "src/vectors/*.mli")
            (glob "src/readers/*.ml") (glob "src/readers/*.mli")
            (glob "src/tracing/*.ml") (glob "src/tracing/*.mli")
            (glob "src/labels/*.ml")]
     :flags compile-flags
     :links [trace-library]
     :stdlib-libraries toolchain-libraries
     :c-link-flags []}))

; The tests that read this project's own files, and those of the frame of the checks. A test
; file is named by its path: a glob would skip a missing one without a word.
(deftarget units
  (ocaml-test
    (merge test-fields
      {:srcs ["tests/linking_test.ml" "tests/frame_test.ml" "src/suite.ml" "src/suite.mli"
              "src/labels/labels.ml" "tests/labels_test.ml"]
       :run-srcs ["build.sexp" (glob "tables/*")]
       :executable :internal
       :links [trace-library]
       :stdlib-libraries toolchain-libraries
       :c-link-flags []})))

; What the harness observes of the host, on a fixture tree of processes that the test makes
; itself. It is a target of its own: the test program starts itself again as its fixtures, so
; it cannot share an executable with another test's main.
(deftarget host-units
  (ocaml-test
    (merge test-fields
      {:srcs ["tests/host_test.ml"
              (glob "src/host/*.ml") (glob "src/host/*.mli")]
       :run-srcs []
       :executable :internal
       :links [trace-library]
       :stdlib-libraries toolchain-libraries
       :c-link-flags []})))

; The box by its command line, with the test executable started again under different names.
(deftarget box-units
  (ocaml-test
    (merge test-fields
      {:srcs ["tests/box_test.ml"
              "src/box/box_call.ml" "src/box/box_call.mli"
              "src/box/box_files.ml" "src/box/box_files.mli"
              "src/box/box_look.ml" "src/box/box_look.mli"
              "src/box/box_plan.ml" "src/box/box_plan.mli"
              "src/box/box_main.ml" "src/box/box_main.mli"
              "src/box/box_process.ml" "src/box/box_process.mli"
              "src/box/box_programs.ml" "src/box/box_programs.mli"]
       :run-srcs []
       :executable :internal
       :links [trace-library]
       :stdlib-libraries toolchain-libraries
       :c-link-flags []})))

; The tables of sites, parsed and pinned row by row, and the readers of a table.
(deftarget sites-units
  (ocaml-test
    (merge test-fields
      {:srcs ["tests/sites_test.ml"
              (glob "src/sites/*.ml") (glob "src/sites/*.mli")]
       :run-srcs [(glob "tables/*")]
       :executable :internal
       :links [trace-library]
       :stdlib-libraries toolchain-libraries
       :c-link-flags []})))

; The readers of the tracer's lines and of the lines of the test command.
(deftarget reader-units
  (ocaml-test
    (merge test-fields
      {:srcs ["tests/reader_test.ml"
              "src/formats/format_text.ml" "src/formats/format_text.mli"
              "src/formats/format_command.ml" "src/formats/format_command.mli"]
       :run-srcs []
       :executable :internal
       :links [trace-library]
       :stdlib-libraries toolchain-libraries
       :c-link-flags []})))

; The tracer's engine, by its interface, on fixtures written in C that are linked into the test
; program, which starts itself again as one of them.
(deftarget tracer-units
  (ocaml-test
    (merge test-fields
      {:srcs ["tests/tracer_test.ml" "src/tracing/tracing_process.ml"
              "src/tracing/tracing_process.mli"]
       :c-stubs ["tests/tracer/fixtures.c"]
       :c-flags strict-flags
       :stdlib-libraries toolchain-libraries
       :links [trace-library]
       :c-link-flags []
       :run-srcs []
       :executable :internal})))
