(ns build.scenario-support)

; Local setup and I/O are small; allow 15 seconds per operation for a loaded host.
(def operation-timeout-ms 15000)
