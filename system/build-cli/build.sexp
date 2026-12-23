(ns build
  {:project "build-cli" :product "build"}
  (:require [build.core :refer [deftarget]]
            [build.engine :refer [program-fields program-links]]
            [build.ocaml :refer [ocaml-binary compile-flags src-modules]]))

(deftarget hlab-build
  (ocaml-binary
    (merge program-fields
      {:output "hlab-build"
       :distribution :relocatable
       :srcs src-modules
       :flags compile-flags
       :links (program-links "build-engine:library" [])})))
