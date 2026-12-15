(build-language 3)
(project "content-addressed-store" #:product "content-addressed-store")
(export #:target ":archive" #:visibility 'public)
(export #:target ":header" #:visibility 'public)
(export #:target ":test-tool" #:visibility 'public)

(files "header"
  #:kind 'c-header
  #:role "content_addressed_store"
  #:srcs '("include/hlab-cas.h"))

(rust-library "lib"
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
  #:srcs '("tests/caller.c")
  #:flags '("-O2" "-Wall" "-Wextra" "-Werror")
  #:links '(":header" ":archive")
  #:c-link-flags '("-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"))
