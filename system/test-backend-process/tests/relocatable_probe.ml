let () =
  match Array.to_list Sys.argv with
  | [_] -> print_endline "relocatable OCaml command ran"
  | [_; "hidden"; path; entry] ->
      let directory = Test_linux.open_directory path in
      let entries =
        Fun.protect ~finally:(fun () -> Unix.close directory) (fun () ->
          Test_linux.names directory)
      in
      if entries <> [] then failwith ("hidden directory is not empty: " ^ path);
      (match Unix.lstat (Filename.concat path entry) with
       | _ -> failwith ("hidden entry exists: " ^ entry)
       | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ());
      print_endline "empty and absent by name"
  | _ -> exit 2
