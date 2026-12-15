(rust-library "other-a"
  #:visibility 'project #:toolchain 'rust #:platform "x86_64-unknown-linux-gnu"
  #:edition "2018" #:optimize "0" #:crate "a" #:flags '()
  #:features '("x") #:cfgs '("special" "mode=\"fixture\"")
  #:root "a.rs" #:srcs '("a.rs") #:links '())

(rust-library "other-b"
  #:visibility 'project #:toolchain 'rust #:platform "x86_64-unknown-linux-gnu"
  #:edition "2021" #:optimize "0" #:crate "other_b" #:flags '()
  #:features '() #:cfgs '()
  #:root "b.rs" #:srcs '("b.rs") #:links '(":other-a"))
