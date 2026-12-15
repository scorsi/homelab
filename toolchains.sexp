(toolchain-catalog 2)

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
  (libraries)
  (uses zig glibc)
  (members (file "zig/c-run.sh"))
  (pins))

(toolchain rust
  (host "x86_64-linux")
  (target "x86_64-unknown-linux-gnu")
  (location bound)
  (launcher "rust/run.sh")
  (libraries)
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
  ; Inventory of the pinned OCaml 5.3 distribution: root CMIs and Stdlib aliases.
  (libraries
    (library stdlib
      "Arg" "Array" "ArrayLabels" "Atomic" "Bigarray" "Bool" "Buffer" "Bytes" "BytesLabels"
      "Callback" "CamlinternalFormat" "CamlinternalFormatBasics" "CamlinternalLazy"
      "CamlinternalMod" "CamlinternalOO" "Char" "Complex" "Condition" "Digest" "Domain" "Dynarray"
      "Effect" "Either" "Ephemeron" "Filename" "Float" "Format" "Fun" "Gc" "Hashtbl" "In_channel"
      "Int" "Int32" "Int64" "Lazy" "Lexing" "List" "ListLabels" "Map" "Marshal" "MoreLabels"
      "Mutex" "Nativeint" "Obj" "Oo" "Option" "Out_channel" "Parsing" "Printexc" "Printf" "Queue"
      "Random" "Result" "Scanf" "Semaphore" "Seq" "Set" "Stack" "StdLabels" "Std_exit" "Stdlib"
      "Stdlib__Arg" "Stdlib__Array" "Stdlib__ArrayLabels" "Stdlib__Atomic" "Stdlib__Bigarray"
      "Stdlib__Bool" "Stdlib__Buffer" "Stdlib__Bytes" "Stdlib__BytesLabels" "Stdlib__Callback"
      "Stdlib__Char" "Stdlib__Complex" "Stdlib__Condition" "Stdlib__Digest" "Stdlib__Domain"
      "Stdlib__Dynarray" "Stdlib__Effect" "Stdlib__Either" "Stdlib__Ephemeron" "Stdlib__Filename"
      "Stdlib__Float" "Stdlib__Format" "Stdlib__Fun" "Stdlib__Gc" "Stdlib__Hashtbl"
      "Stdlib__In_channel" "Stdlib__Int" "Stdlib__Int32" "Stdlib__Int64" "Stdlib__Lazy"
      "Stdlib__Lexing" "Stdlib__List" "Stdlib__ListLabels" "Stdlib__Map" "Stdlib__Marshal"
      "Stdlib__MoreLabels" "Stdlib__Mutex" "Stdlib__Nativeint" "Stdlib__Obj" "Stdlib__Oo"
      "Stdlib__Option" "Stdlib__Out_channel" "Stdlib__Parsing" "Stdlib__Printexc" "Stdlib__Printf"
      "Stdlib__Queue" "Stdlib__Random" "Stdlib__Result" "Stdlib__Scanf" "Stdlib__Semaphore"
      "Stdlib__Seq" "Stdlib__Set" "Stdlib__Stack" "Stdlib__StdLabels" "Stdlib__String"
      "Stdlib__StringLabels" "Stdlib__Sys" "Stdlib__Type" "Stdlib__Uchar" "Stdlib__Unit"
      "Stdlib__Weak" "String" "StringLabels" "Sys" "Type" "Uchar" "Unit" "Weak")
    (library unix "Unix" "UnixLabels"))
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
