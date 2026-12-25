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
