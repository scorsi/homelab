(* The witness that the system tests of build run: it prints how it was started. *)

let () =
  Printf.printf "argv0: %s\n" Sys.argv.(0);
  for number = 1 to Array.length Sys.argv - 1 do
    Printf.printf "argument %d: %S\n" number Sys.argv.(number)
  done
