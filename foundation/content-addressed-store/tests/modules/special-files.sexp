(ns content-addressed-store.special-files
  (:require [content-addressed-store.cases :refer [create-store operation-timeout-ms program
                                                  refused-with? start-case store-command together]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(deftest rejects-character-device [store log]
  (t/with-environment [e store {} operation-timeout-ms]
    (step log "import a tree with a character device"
      (let [c (start-case e "special-files")
            source (str (get c :dir) "/device-source")
            nested (str source "/nested")
            device (str nested "/device")
            invocation (str (get c :dir) "/import")]
        (create-store e c)
        (together e [["mkdir" nested]
                     ["write" device ""]
                     ["bound" "/dev/null" device]
                     (into ["run" invocation operation-timeout-ms "--"]
                           (store-command c ["import" (get c :store) source]))]
                  (+ operation-timeout-ms 5000))
        (let [result (program e c invocation)]
          (is (refused-with? result "special files cannot be imported:")
              (str "import fails with 'special files cannot be imported:': " (get result :stderr)))
          (is (refused-with? result "device-source/nested/device")
              (str "the diagnostic holds the path device-source/nested/device: "
                   (get result :stderr))))))))
