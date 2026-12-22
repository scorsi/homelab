(rust-library "other-a"
  #:edition "2018" #:optimize "0" #:crate "a" #:flags '()
  #:features '("x") #:cfgs '("special" "mode=\"fixture\"")
  #:root "a.rs" #:srcs '("a.rs") #:links '())

(rust-library "other-b"
  #:edition "2021" #:optimize "0" #:crate "other_b" #:flags '()
  #:features '() #:cfgs '()
  #:root "b.rs" #:srcs '("b.rs") #:links '(":other-a"))
