(ns build.case.toolchains
  (:require [build.cases :as k]
            [build.scenario-support :refer [operation-timeout-ms]]
            [sexp-lang.test :refer [deftest is]]
            [test.scenario :as t :refer [step]]))

(def app "p:app")
(def control "p:control")
(def labels [app control])

(defn- text [e c path]
  (t/read-file e (k/relative c path) operation-timeout-ms))

(defn- driver-path [c]
  (str (get c :toolchain) "/rust/driver.sh"))

(defn- driver-log [c]
  (str (get c :dir) "/drivers-ran"))

(defn- install-driver [e c driver name waits?]
  (let [barrier (str (get c :dir) "/" name)]
    (k/box e ["write" (str driver ".plan")
              (str "append " (driver-log c) " " name "\n"
                   (when waits? (str "mark " barrier "-ready\nwait " barrier "-release 60000\n"))
                   "exec " (get c :toolchain) "/rust/driver-real.sh\n")])))

(defn- at-barrier [e c tag driver edit row]
  (let [dir (get c :dir)
        name (str dir "/" tag)
        ready (str dir "/" driver "-ready")
        release (str dir "/" driver "-release")
        wait-ms k/program-build-ms
        before (k/launch-count e c)
        command (k/build-command c (get c :config) tag [] labels)
        steps [(into ["start" name "--"] command) ["await-file" ready wait-ms]
               edit ["write" release ""] ["wait" name wait-ms]]]
    (k/together e steps (+ wait-ms wait-ms operation-timeout-ms)
                [["start" "built/hlab-build" row] ["await-file" ready row]
                 [(first edit) (second edit) row] ["write" release row] ["wait" name row]])
    (k/held-to e c tag before)))

(defn- build [e c tag]
  (k/build e c tag [] labels k/program-build-ms))

(defn- plan [e c tag]
  (let [p (k/plan e c tag [] labels operation-timeout-ms)]
    (is (= 0 (get-in p [:run :exit])) (str tag ": plan status 0: " (get-in p [:run :stderr])))
    p))

(defn- compile-keys [result verb]
  (mapv (fn [label] (k/key-of (get result :run) verb label "compile")) labels))

(defn- action-keys [result app-verb control-verb]
  (let [run (get result :run)]
    [(k/key-of run app-verb app "compile")
     (k/key-of run control-verb control "compile") (k/key-of run control-verb control "run")]))

(defn- compile-action [planned target]
  (str (get planned :actions) "/p/" target "/compile.action"))

(defn- launcher-kept? [e c]
  (k/same-bytes? e (str (get c :toolchain) "/rust/run.sh") (str (k/pinned-root e) "/rust/run.sh")))

(deftest toolchains [case log]
  (t/with-environment [e case {} operation-timeout-ms]
    (let [empty (k/start-case e "toolchains")
          _ (k/add-fixture e empty "toolchains")
          c (k/private-rust-root e empty)
          tc (get c :toolchain)
          driver (driver-path c)
          probe (str tc "/rust/distribution/identity-probe")
          cache (str (get c :scratch) "/action/work/.zig-cache/global")
          sentinel (str cache "/previous-action")
          old-drivers "app-old\n"
          two-drivers "app-old\napp-new\n"
          _ (k/create-store e c)
          _ (k/box e ["write" probe "before\n"])
          planned (step log "planned"
                    (k/with-row "planned: status 0"
                      (fn []
                        (install-driver e c driver "app-old" true)
                        (plan e c "before"))))
          initial (step log "initial"
                    (k/with-row "initial: a file of the installed tree that is no member changes no key and stops no build"
                      (fn []
                        (let [b (at-barrier e c "initial" "app-old" ["append" probe "after\n" "1"]
                                            "initial: the declared driver linked")]
                          (is (= 0 (get-in b [:run :exit])) (str "initial: status 0: " (get-in b [:run :stderr])))
                          (is (= 3 (count (get b :requests)))
                              "initial: three requests: the two compilations and the run of the control")
                          (is (= old-drivers (text e c (driver-log c)))
                              "initial: drivers-ran is the line app-old: the declared driver linked")
                          (let [keys (compile-keys b "executed")]
                            (is (and (every? some? keys) (= keys (compile-keys planned "action")))
                                "initial: the keys executed for p:app and p:control compile are those of planned"))
                          (is (some? (k/key-of (get b :run) "executed" control "run"))
                              "initial: the run of p:control executed")
                          b))))
          old (action-keys initial "executed" "executed")]
      (step log "warm"
        (k/with-row "warm: no request; the three actions hit under the keys of initial"
          (fn []
            (let [b (build e c "warm")]
              (is (= 0 (get-in b [:run :exit])) "warm: status 0")
              (is (= [] (get b :requests)) "warm: no request")
              (is (= old (action-keys b "hit" "hit")) "warm: the three actions hit under the keys of initial")))))
      (let [offline
            (step log "offline"
              (k/with-row "offline: a toolchain is the files that the catalog declares for it"
                (fn []
                  (let [before (k/launch-count e c)]
                    ; Trailing bytes change the measured ELF file without changing how it runs.
                    (k/box e ["append" driver "# driver edited offline\n" "1"])
                    (let [[driver-app driver-control] (compile-keys (plan e c "driver-only") "action")]
                      (is (and (some? driver-app) (not= (first old) driver-app))
                          "offline: the key of p:app is there and is another after editing driver.sh alone")
                      (is (= (second old) driver-control) "offline: the key of p:control is the same")
                      (install-driver e c driver "app-new" false)
                      (is (launcher-kept? e c) "offline: TC/rust/run.sh has the bytes of RUN/rust/run.sh")
                      (let [p (plan e c "offline")
                            [new-app new-control] (compile-keys p "action")]
                        (is (and (some? new-app) (not= driver-app new-app) (not= (first old) new-app))
                            "offline: the key of p:app is there and is another after editing the declared plan")
                        (is (= (second old) new-control) "offline: the key of p:control is the same")
                        (is (k/same-bytes? e (compile-action planned "control") (compile-action p "control"))
                            "offline: the compile.action of p:control has the bytes of that of planned")
                        (is (= before (k/launch-count e c)) "offline: no launch")
                        (is (= old-drivers (text e c (driver-log c)))
                            "offline: drivers-ran is one line: a plan starts nothing")
                        p))))))
            new-keys (assoc old 0 (first (compile-keys offline "action")))]
        (step log "changed"
          (k/with-row "changed: p:app executed under the key of offline"
            (fn []
              (let [b (build e c "changed")
                    program (str (get b :out) "/p/app/app")]
                (is (= 0 (get-in b [:run :exit])) (str "changed: status 0: " (get-in b [:run :stderr])))
                (is (= new-keys (action-keys b "executed" "hit"))
                    "changed: p:app executed under the key of offline; the two actions of p:control hit under their keys")
                (is (= 1 (count (get b :requests))) "changed: one request")
                (is (= two-drivers (text e c (driver-log c))) "changed: drivers-ran is app-old, app-new")
                (let [run (t/succeeded
                            (t/run e (assoc t/plain-fields :arguments [program]) operation-timeout-ms))]
                  (is (= "linked with the measured toolchain\n" (get run :stdout))
                      "changed: OUT/p/app/app prints linked with the measured toolchain"))
                (is (= [cache "directory"] (first (k/listing e [cache])))
                    "changed: scratch/action/work/.zig-cache/global is a directory")
                (is (not (k/present? e (str tc "/zig/global-cache")))
                    "changed: TC/zig/global-cache is absent: the caches of the linker are of the action")))))
        (step log "control"
          (k/with-row "control: same-bytes? says no of the compile.action of p:app"
            (fn []
              (is (not (k/same-bytes? e (compile-action planned "app") (compile-action offline "app")))
                  "control: same-bytes? says no of the compile.action of p:app in planned and offline")))
          (k/with-row "control: kept? says no when a tree changes mode"
            (fn []
              (let [tree (str (get c :dir) "/index-control")]
                (k/box e ["mkdir" tree])
                (k/box e ["mode" "0700" tree])
                (k/keep-tree e tree)
                (k/box e ["mode" "0755" tree])
                (is (not (k/kept? e tree)) "control: kept? says no when a tree changes mode")))))
        (step log "again"
          (k/with-row "again: the three hit under the same keys; no request"
            (fn []
              (k/box e ["write" sentinel ""])
              (let [b (build e c "again")]
                (is (= 0 (get-in b [:run :exit])) "again: status 0")
                (is (= new-keys (action-keys b "hit" "hit")) "again: the three hit under the same keys")
                (is (= [] (get b :requests)) "again: no request")
                (is (= two-drivers (text e c (driver-log c))) "again: drivers-ran is two lines")))))
        (step log "live-driver"
          (k/with-row "live-driver: status 1, inputs-changed, p:app rejected"
            (fn []
              (let [waiter (str driver ".wait")
                    ; Have the driver exec the stand-in that waits, freeing its own ELF
                    ; file for an in-place edit after the barrier.
                    _ (k/box e ["copy" driver waiter])
                    _ (install-driver e c waiter "app-live" true)
                    _ (k/box e ["write" (str driver ".plan") (str "exec " waiter "\n")])
                    key (first (compile-keys (plan e c "live") "action"))
                    index (get c :index)
                    _ (is (and (some? key) (not= key (first new-keys)))
                          "live-driver: the waiting driver has a new p:app key")
                    ; Publication can create the key's shard before validating inputs.
                    _ (k/box e ["mkdir" (str index "/entries/" (subs key 0 2))])
                    _ (k/keep-tree e index)
                    b (at-barrier e c "live" "app-live" ["append" driver "# driver edited while linking\n" "1"]
                                  "live-driver: the driver is edited while linking")
                    run (get b :run)
                    out (get b :out)]
                (is (= 1 (get run :exit)) (str "live-driver: status 1: " (get run :stderr)))
                (is (= "inputs-changed" (k/error-code run)) "live-driver: inputs-changed")
                (is (= key (k/key-of run "rejected" app "compile")) "live-driver: p:app rejected under its planned key")
                (is (= [1 1] [(count (get b :requests)) (get b :launches)])
                    "live-driver: one request and one launch")
                (is (not (k/present? e sentinel))
                    "live-driver: previous-action is absent: an action starts in a new directory")
                (is (contains? #{[[out "absent"]] [[out "directory"]]} (k/listing e [out]))
                    "live-driver: nothing under its output")
                (is (k/kept? e index) "live-driver: the index is the same tree")
                (is (launcher-kept? e c) "live-driver: TC/rust/run.sh still has the bytes of RUN/rust/run.sh")))))))))
