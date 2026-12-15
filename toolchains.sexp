(toolchain-catalog 1)

(component zig
  (members (file "zig/run.sh"))
  (pins (pin "bootstrap/pins/zig-x86_64-linux/archive.sha256" "pins/zig-x86_64-linux/archive.sha256")))

(component glibc
  (members (file "glibc-runtime/env.sh"))
  (pins
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/libc6.sha256" "pins/glibc-runtime-x86_64-linux/libc6.sha256")
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/libgcc-s1.sha256" "pins/glibc-runtime-x86_64-linux/libgcc-s1.sha256")
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/libzstd1.sha256" "pins/glibc-runtime-x86_64-linux/libzstd1.sha256")
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/zlib1g.sha256" "pins/glibc-runtime-x86_64-linux/zlib1g.sha256")))

(toolchain c
  (host "x86_64-linux")
  (target "x86_64-unknown-linux-gnu")
  (location bound)
  (launcher "zig/c-run.sh")
  (uses zig glibc)
  (members (file "zig/c-run.sh"))
  (pins))

(toolchain rust
  (host "x86_64-linux")
  (target "x86_64-unknown-linux-gnu")
  (location bound)
  (launcher "rust/run.sh")
  (uses zig glibc)
  (members (file "rust/run.sh") (file "rust/driver.sh"))
  (pins
    (pin "bootstrap/pins/rust-x86_64-linux/archive.sha256" "pins/rust-x86_64-linux/archive.sha256")
    (pin "bootstrap/pins/rust-x86_64-linux/rust-std.sha256" "pins/rust-x86_64-linux/rust-std.sha256")))

(toolchain ocaml
  (host "x86_64-linux")
  (target "x86_64-unknown-linux-gnu")
  (location bound)
  (launcher "ocaml/run.sh")
  (uses zig glibc)
  (members (file "ocaml/run.sh")
    (file "ocaml/drivers/x86_64-linux-gnu-ar")
    (file "ocaml/drivers/x86_64-linux-gnu-as")
    (file "ocaml/drivers/x86_64-linux-gnu-gcc")
    (file "ocaml/drivers/x86_64-linux-gnu-ld"))
  (pins
    (pin "bootstrap/pins/ocaml-x86_64-linux/archive.sha256" "pins/ocaml-x86_64-linux/archive.sha256")
    (pin "bootstrap/pins/ocaml-x86_64-linux/libstdlib-ocaml.sha256" "pins/ocaml-x86_64-linux/libstdlib-ocaml.sha256")
    (pin "bootstrap/pins/ocaml-x86_64-linux/libstdlib-ocaml-dev.sha256" "pins/ocaml-x86_64-linux/libstdlib-ocaml-dev.sha256")))
