(ns build
  {:project "package-systemtest" :product "package"}
  (:require [build.core :refer [deftarget]]
            [build.files :refer [files]]))

(deftarget tool-fixtures
  (files {:kind :data
          :role "fixture"
          :srcs ["fixtures/tool/candidate.obj"
                 "fixtures/tool/count.obj"
                 "fixtures/tool/empty-requirements.obj"
                 "fixtures/tool/kind-before-version.obj"
                 "fixtures/tool/kind.obj"
                 "fixtures/tool/node-magic.bin"
                 "fixtures/tool/node-short.bin"
                 "fixtures/tool/node-trailing.bin"
                 "fixtures/tool/origin.obj"
                 "fixtures/tool/payload-magic.obj"
                 "fixtures/tool/payload-short.obj"
                 "fixtures/tool/payload-trailing.obj"
                 "fixtures/tool/reference-algorithm.bin"
                 "fixtures/tool/reference-count.obj"
                 "fixtures/tool/reference-kind.obj"
                 "fixtures/tool/references.txt"
                 "fixtures/tool/requirement-tag.obj"
                 "fixtures/tool/rich-package.obj"
                 "fixtures/tool/truncated.obj"
                 "fixtures/tool/version.obj"]}))

; files exports basenames, so keep the two projects' build and package files apart.
(deftarget packaged-sample-fixtures
  (files {:kind :data :role "sample"
          :srcs ["fixtures/packaged/system/sample/build.sexp.in"
                 "fixtures/packaged/system/sample/package.sexp"
                 "fixtures/packaged/system/sample/sample.ml"
                 "fixtures/packaged/system/sample/data.txt"]}))

(deftarget packaged-sample-tool-fixtures
  (files {:kind :data :role "sample-tool"
          :srcs ["fixtures/packaged/system/sample-tool/build.sexp.in"
                 "fixtures/packaged/system/sample-tool/package.sexp"
                 "fixtures/packaged/system/sample-tool/tool.ml"]}))
