(toolchain-catalog 2)
(component payload
  (members (file "driver.sh"))
  (pins (pin "bootstrap/pins/vector/payload.sha256" "snapshot.sha256")))
(toolchain rust
  (host "x86_64-linux") (target "x86_64-unknown-linux-gnu")
  (location relocatable) (launcher "launcher.sh") (uses payload)
  (members (file "launcher.sh")) (pins)
  (libraries (library optional "Extra") (library base "Second" "First")))
