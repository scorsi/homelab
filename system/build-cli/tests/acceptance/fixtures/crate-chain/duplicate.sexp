(deftarget other-a
  (rust-library
    {:edition "2018" :optimize "0" :crate "a" :flags []
     :features ["x"] :cfgs ["special" "mode=\"fixture\""]
     :root "a.rs" :srcs ["a.rs"] :links []}))

(deftarget other-b
  (rust-library
    {:edition "2021" :optimize "0" :crate "other_b" :flags []
     :features [] :cfgs []
     :root "b.rs" :srcs ["b.rs"] :links [other-a]}))
