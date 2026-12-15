(build-language 2)
(project "content-addressed-store" #:product "content-addressed-store")
(define abi-archive ":archive")
(alias "archive" #:target abi-archive)
(alias "header" #:target ":header")
(alias "test-tool" #:target ":test-tool")

(files "header"
  #:visibility 'public
  #:kind 'c-header
  #:role "content_addressed_store"
  #:srcs '("include/hlab-cas.h"))

(rust-library "lib"
  #:visibility 'project
  #:toolchain 'rust
  #:platform "x86_64-unknown-linux-gnu"
  #:edition "2024"
  #:features '()
  #:cfgs '()
  #:optimize "2"
  #:crate "content_addressed_store"
  #:flags '("-Cpanic=unwind")
  #:root "src/lib.rs"
  #:srcs (list (glob "src/*.rs"))
  #:links '())

(rust-staticlib "archive"
  #:visibility 'public
  #:toolchain 'rust
  #:platform "x86_64-unknown-linux-gnu"
  #:edition "2024"
  #:features '()
  #:cfgs '()
  #:optimize "2"
  #:crate "content_addressed_store"
  #:flags '("-Cpanic=unwind" "-Crelocation-model=pic")
  #:root "src/lib.rs"
  #:srcs (list (glob "src/*.rs"))
  #:links '())

(rust-binary "test-tool"
  #:visibility 'public
  #:toolchain 'rust
  #:platform "x86_64-unknown-linux-gnu"
  #:edition "2024"
  #:features '()
  #:cfgs '()
  #:optimize "2"
  #:crate "cas_test_tool"
  #:flags '("-Cpanic=abort")
  #:root "tests/tool.rs"
  #:srcs (list "tests/tool.rs")
  #:links '(":lib")
  #:output "cas-test-tool")

(rust-test "test"
  #:visibility 'project
  #:toolchain 'rust
  #:platform "x86_64-unknown-linux-gnu"
  #:edition "2024"
  #:features '()
  #:cfgs '()
  #:optimize "0"
  #:crate "content_addressed_store"
  #:flags '()
  #:root "src/lib.rs"
  #:srcs (list (glob "src/*.rs") "tests/unit.rs" "tests/canonical.rs" "tests/import.rs" "tests/canonical.tsv" "tests/blake3-official.tsv")
  #:run-srcs '()
  #:links '())

(c-test "caller"
  #:visibility 'project
  #:toolchain 'c
  #:platform "x86_64-unknown-linux-gnu"
  #:srcs '("tests/caller.c")
  #:flags '("-O2" "-Wall" "-Wextra" "-Werror")
  #:links (list ":header" abi-archive)
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"))
