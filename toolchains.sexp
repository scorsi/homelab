(toolchain-catalog 1)

(component zig
  (members (file "zig/run.sh") (file "zig/distribution/zig") (tree "zig/distribution/lib"))
  (pins (pin "bootstrap/pins/zig-x86_64-linux/archive.sha256" "pins/zig-x86_64-linux/archive.sha256")))

(component glibc
  (members (file "glibc-runtime/env.sh") (tree "glibc-runtime/lib"))
  (pins
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/libc6.sha256" "pins/glibc-runtime-x86_64-linux/libc6.sha256")
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/libgcc-s1.sha256" "pins/glibc-runtime-x86_64-linux/libgcc-s1.sha256")
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/libzstd1.sha256" "pins/glibc-runtime-x86_64-linux/libzstd1.sha256")
    (pin "bootstrap/pins/glibc-runtime-x86_64-linux/zlib1g.sha256" "pins/glibc-runtime-x86_64-linux/zlib1g.sha256")))

(toolchain rust
  (host "x86_64-linux")
  (target "x86_64-unknown-linux-gnu")
  (location bound)
  (launcher "rust/run.sh")
  (uses zig glibc)
  (members (file "rust/run.sh") (file "rust/driver.sh")
           (file "rust/distribution/bin/rustc") (tree "rust/distribution/lib"))
  (pins
    (pin "bootstrap/pins/rust-x86_64-linux/archive.sha256" "pins/rust-x86_64-linux/archive.sha256")
    (pin "bootstrap/pins/rust-x86_64-linux/rust-std.sha256" "pins/rust-x86_64-linux/rust-std.sha256")))
