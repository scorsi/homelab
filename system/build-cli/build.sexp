(ns build
  {:project "build-cli" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.engine :refer [program-links toolchain-libraries]]
            [build.ocaml :refer [ocaml-binary compile-flags src-modules]]
            [build.rust :refer [archive-link-flags]]))

(deftarget ^{:export :product} hlab-build
  (ocaml-binary
    {:output "hlab-build"
     :distribution :relocatable
     :srcs src-modules
     :flags compile-flags
     :links (program-links "build-engine:library" [])
     :stdlib-libraries toolchain-libraries
     :c-link-flags archive-link-flags}))
