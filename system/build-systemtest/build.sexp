(ns build
  {:project "build-systemtest" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.files :refer [files]]))

(deftarget evaluation-config
  (files {:kind :data :role "config" :srcs ["fixtures/evaluation/config"]}))

(deftarget language-project
  (files {:kind :data :role "project" :srcs ["fixtures/evaluation/workspace/foundation/sexp-lang/project.sexp"]}))

(deftarget engine-project
  (files {:kind :data :role "project" :srcs ["fixtures/evaluation/workspace/system/build-engine/project.sexp"]}))

(deftarget sample-project
  (files {:kind :data
          :role "project"
          :srcs ["fixtures/evaluation/workspace/system/sample/project.sexp"
                 "fixtures/evaluation/workspace/system/sample/greeting.txt"
                 "fixtures/evaluation/workspace/system/sample/farewell.txt"]}))

(deftarget fresh-state
  (files {:kind :data :role "state" :srcs ["fixtures/fresh/state/fixture.txt"]}))

(deftarget distribution-field
  (files {:kind :data
          :role "project"
          :srcs ["fixtures/distribution-field/project.sexp"
                 "fixtures/distribution-field/main.ml"]}))

(deftarget traces
  (files {:kind :data :role "traces" :srcs ["fixtures/traces/README"]}))

(deftarget inspector-index-entries
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/index-entry/valid.entry"
                 "fixtures/inspector/index-entry/short-header.entry"
                 "fixtures/inspector/index-entry/wrong-header.entry"
                 "fixtures/inspector/index-entry/invalid-utf8.entry"
                 "fixtures/inspector/index-entry/name-space.entry"
                 "fixtures/inspector/index-entry/name-line-feed.entry"
                 "fixtures/inspector/index-entry/bad-executable.entry"
                 "fixtures/inspector/index-entry/truncated-checksum.entry"
                 "fixtures/inspector/index-entry/unused-bytes.entry"
                 "fixtures/inspector/index-entry/out-of-order.entry"
                 "fixtures/inspector/index-entry/duplicate-name.entry"
                 "fixtures/inspector/index-entry/bad-kind.entry"
                 "fixtures/inspector/index-entry/bad-algorithm.entry"]}))

(deftarget inspector-data-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/data/values.sexp"
                 "fixtures/inspector/data/empty.sexp"
                 "fixtures/inspector/data/empty-map.sexp"
                 "fixtures/inspector/data/not-a-map.sexp"
                 "fixtures/inspector/data/nested-order.sexp"
                 "fixtures/inspector/data/duplicate-key.sexp"
                 "fixtures/inspector/data/non-keyword.sexp"
                 "fixtures/inspector/data/no-final-lf.sexp"
                 "fixtures/inspector/data/first-bad-line.sexp"
                 "fixtures/inspector/data/odd-map.sexp"
                 "fixtures/inspector/data/open-bracket.sexp"
                 "fixtures/inspector/data/open-string.sexp"
                 "fixtures/inspector/data/trailing-form.sexp"
                 "fixtures/inspector/data/dispatch.sexp"
                 "fixtures/inspector/data/quote.sexp"
                 "fixtures/inspector/data/metadata.sexp"
                 "fixtures/inspector/data/deref.sexp"
                 "fixtures/inspector/data/unquote.sexp"
                 "fixtures/inspector/data/backslash.sexp"
                 "fixtures/inspector/data/comment.sexp"
                 "fixtures/inspector/data/invalid-utf8.sexp"]}))

(deftarget inspector-definitions-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/definitions/module.sexp"
                 "fixtures/inspector/definitions/unmatched-bracket.sexp"
                 "fixtures/inspector/definitions/unclosed-string.sexp"]}))

(deftarget inspector-action-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/action/valid.action"
                 "fixtures/inspector/action/short-header.action"
                 "fixtures/inspector/action/wrong-version.action"
                 "fixtures/inspector/action/truncated-toolchain.action"
                 "fixtures/inspector/action/trailing.action"
                 "fixtures/inspector/action/unknown-atom.action"
                 "fixtures/inspector/action/empty-steps.action"
                 "fixtures/inspector/action/environment-order.action"
                 "fixtures/inspector/action/environment-duplicate.action"
                 "fixtures/inspector/action/inputs-order.action"
                 "fixtures/inspector/action/consumed-order.action"
                 "fixtures/inspector/action/bad-executable.action"
                 "fixtures/inspector/action/relative-scratch-root.action"
                 "fixtures/inspector/action/parent-cwd.action"
                 "fixtures/inspector/action/nul-path.action"
                 "fixtures/inspector/action/path-collision.action"
                 "fixtures/inspector/action/file-output-path-collision.action"
                 "fixtures/inspector/action/duplicate-output-path.action"
                 "fixtures/inspector/action/output-step-range.action"
                 "fixtures/inspector/action/non-executable-program.action"
                 "fixtures/inspector/action/produced-is-mount.action"
                 "fixtures/inspector/action/no-earlier-step.action"
                 "fixtures/inspector/action/trailing-before-cross-check.action"
                 "fixtures/inspector/action/undeclared-mount.action"]}))

(deftarget inspector-summary-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/summary/bad-algorithm.summary"
                 "fixtures/inspector/summary/bad-executable.summary"
                 "fixtures/inspector/summary/base.summary"
                 "fixtures/inspector/summary/duplicate-dependency.summary"
                 "fixtures/inspector/summary/empty.summary"
                 "fixtures/inspector/summary/fields-duplicate.summary"
                 "fixtures/inspector/summary/fields-order.summary"
                 "fixtures/inspector/summary/first-reason.summary"
                 "fixtures/inspector/summary/glob-outside.summary"
                 "fixtures/inspector/summary/huge-count.summary"
                 "fixtures/inspector/summary/huge-length.summary"
                 "fixtures/inspector/summary/identity-leading-zero.summary"
                 "fixtures/inspector/summary/identity-no-name.summary"
                 "fixtures/inspector/summary/identity-no-number.summary"
                 "fixtures/inspector/summary/identity-no-space.summary"
                 "fixtures/inspector/summary/identity-not-number.summary"
                 "fixtures/inspector/summary/identity-trailing-space.summary"
                 "fixtures/inspector/summary/identity-two-spaces.summary"
                 "fixtures/inspector/summary/identity-zero.summary"
                 "fixtures/inspector/summary/inputs-duplicate.summary"
                 "fixtures/inspector/summary/inputs-order.summary"
                 "fixtures/inspector/summary/invalid-utf8.summary"
                 "fixtures/inspector/summary/labels-extra.summary"
                 "fixtures/inspector/summary/labels-missing.summary"
                 "fixtures/inspector/summary/labels-other.summary"
                 "fixtures/inspector/summary/list-tag-in-list.summary"
                 "fixtures/inspector/summary/names-duplicate.summary"
                 "fixtures/inspector/summary/names-order.summary"
                 "fixtures/inspector/summary/other-version.summary"
                 "fixtures/inspector/summary/overlong-utf8.summary"
                 "fixtures/inspector/summary/projects-duplicate.summary"
                 "fixtures/inspector/summary/projects-order.summary"
                 "fixtures/inspector/summary/scalar-tag-five.summary"
                 "fixtures/inspector/summary/scalar-tag-zero.summary"
                 "fixtures/inspector/summary/short-header.summary"
                 "fixtures/inspector/summary/targets-duplicate.summary"
                 "fixtures/inspector/summary/targets-order.summary"
                 "fixtures/inspector/summary/trailing.summary"
                 "fixtures/inspector/summary/tree-reference.summary"
                 "fixtures/inspector/summary/truncated.summary"
                 "fixtures/inspector/summary/unknown-dependency.summary"
                 "fixtures/inspector/summary/valid.summary"
                 "fixtures/inspector/summary/wrong-kind.summary"
                 "fixtures/inspector/summary/wrong-magic.summary"]}))

(deftarget inspector-bundle-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/bundle/base.bundle"
                 "fixtures/inspector/bundle/empty.bundle"
                 "fixtures/inspector/bundle/exports-duplicate.bundle"
                 "fixtures/inspector/bundle/exports-order.bundle"
                 "fixtures/inspector/bundle/fields-duplicate.bundle"
                 "fixtures/inspector/bundle/fields-order.bundle"
                 "fixtures/inspector/bundle/glob-outside.bundle"
                 "fixtures/inspector/bundle/invalid-utf8.bundle"
                 "fixtures/inspector/bundle/other-version.bundle"
                 "fixtures/inspector/bundle/packages-duplicate.bundle"
                 "fixtures/inspector/bundle/packages-order.bundle"
                 "fixtures/inspector/bundle/scalar-tag.bundle"
                 "fixtures/inspector/bundle/set-beyond-file.bundle"
                 "fixtures/inspector/bundle/set-kind.bundle"
                 "fixtures/inspector/bundle/set-short-length.bundle"
                 "fixtures/inspector/bundle/set-trailing.bundle"
                 "fixtures/inspector/bundle/set-version.bundle"
                 "fixtures/inspector/bundle/short-header.bundle"
                 "fixtures/inspector/bundle/targets-duplicate.bundle"
                 "fixtures/inspector/bundle/targets-order.bundle"
                 "fixtures/inspector/bundle/trailing.bundle"
                 "fixtures/inspector/bundle/truncated.bundle"
                 "fixtures/inspector/bundle/valid.bundle"
                 "fixtures/inspector/bundle/visibility-three.bundle"
                 "fixtures/inspector/bundle/visibility-zero.bundle"
                 "fixtures/inspector/bundle/wrong-kind.bundle"]}))

(deftarget inspector-report-inputs
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/inspector/report/abi-tag.report"
                 "fixtures/inspector/report/artifacts-duplicate.report"
                 "fixtures/inspector/report/artifacts-order.report"
                 "fixtures/inspector/report/bad-algorithm.report"
                 "fixtures/inspector/report/bad-executable.report"
                 "fixtures/inspector/report/base.report"
                 "fixtures/inspector/report/beside-itself.report"
                 "fixtures/inspector/report/beside-missing-first.report"
                 "fixtures/inspector/report/beside-missing-late.report"
                 "fixtures/inspector/report/beside-missing.report"
                 "fixtures/inspector/report/beside-name-dot.report"
                 "fixtures/inspector/report/beside-name-dotdot.report"
                 "fixtures/inspector/report/beside-name-empty.report"
                 "fixtures/inspector/report/beside-name-nul.report"
                 "fixtures/inspector/report/beside-name-slash.report"
                 "fixtures/inspector/report/invalid-utf8.report"
                 "fixtures/inspector/report/kind-tag-five.report"
                 "fixtures/inspector/report/kind-tag-zero.report"
                 "fixtures/inspector/report/name-dot.report"
                 "fixtures/inspector/report/name-dotdot.report"
                 "fixtures/inspector/report/name-empty.report"
                 "fixtures/inspector/report/name-nul.report"
                 "fixtures/inspector/report/name-slash.report"
                 "fixtures/inspector/report/no-target.report"
                 "fixtures/inspector/report/other-version.report"
                 "fixtures/inspector/report/path-dot.report"
                 "fixtures/inspector/report/path-dotdot.report"
                 "fixtures/inspector/report/path-empty-component.report"
                 "fixtures/inspector/report/path-empty.report"
                 "fixtures/inspector/report/path-final-slash.report"
                 "fixtures/inspector/report/path-relative.report"
                 "fixtures/inspector/report/producer-tag.report"
                 "fixtures/inspector/report/req-beside-duplicate.report"
                 "fixtures/inspector/report/req-beside-order.report"
                 "fixtures/inspector/report/req-capability-duplicate.report"
                 "fixtures/inspector/report/req-capability-first.report"
                 "fixtures/inspector/report/req-capability-name-order.report"
                 "fixtures/inspector/report/req-capability-path-order.report"
                 "fixtures/inspector/report/requirement-tag-three.report"
                 "fixtures/inspector/report/requirement-tag-zero.report"
                 "fixtures/inspector/report/short-header.report"
                 "fixtures/inspector/report/targets-duplicate.report"
                 "fixtures/inspector/report/targets-order.report"
                 "fixtures/inspector/report/trailing.report"
                 "fixtures/inspector/report/tree-reference.report"
                 "fixtures/inspector/report/truncated.report"
                 "fixtures/inspector/report/valid.report"
                 "fixtures/inspector/report/wrong-kind.report"]}))
