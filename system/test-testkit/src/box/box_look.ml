open Box_call

let root () = print_string (on "." Unix.getcwd ^ "\n")

(* [shown] is what the line says; [path] is what is looked at. *)
let rec line shown path =
  let say what = Printf.printf "%s %s\n" shown what in
  match lstat path with
  | None -> say "absent"
  | Some stats ->
      match stats.st_kind with
      | S_REG ->
          say (Printf.sprintf "file %s %Ld"
                 (if stats.st_perm land 0o100 <> 0 then "executable" else "plain") stats.st_size)
      | S_DIR ->
          say "directory";
          List.iter (fun name -> line (shown ^ "/" ^ name) (Filename.concat path name))
            (entries path)
      | S_LNK -> say ("link " ^ on path (fun () -> Unix.readlink path))
      | S_CHR | S_BLK | S_FIFO | S_SOCK -> say "other"

let list path = line path (last path)

let modes path =
  let rec line shown path =
    match lstat path with
    | None -> Printf.printf "%s absent\n" shown
    | Some stats ->
        Printf.printf "%s %04o\n" shown stats.st_perm;
        if stats.st_kind = S_DIR then
          List.iter (fun name -> line (shown ^ "/" ^ name) (Filename.concat path name))
            (entries path)
  in
  line path (last path)

let same_bytes a b =
  let read path =
    try In_channel.with_open_bin path In_channel.input_all
    with Sys_error message -> raise (Failed (path, message))
  in
  String.equal (read a) (read b)

let same_tree a b =
  let differences = ref [] in
  let note relative text = differences := (relative, text) :: !differences in
  let rec directories relative a b =
    let rec merge = function
      | [], [] -> ()
      | name :: rest, [] -> only "A" name; merge (rest, [])
      | [], name :: rest -> only "B" name; merge ([], rest)
      | (first :: rest as left), (second :: others as right) ->
          let order = String.compare first second in
          if order < 0 then (only "A" first; merge (rest, right))
          else if order > 0 then (only "B" second; merge (left, others))
          else (both first; merge (rest, others))
    and only side name =
      let path = relative ^ name in
      note path ("only in " ^ side ^ ": " ^ path)
    and both name =
      compared (relative ^ name) (Filename.concat a name) (Filename.concat b name)
    in
    merge (entries a, entries b)
  and compared path a b =
    let found file = match lstat file with Some stats -> stats | None -> refuse file ENOENT in
    let first = found a and second = found b in
    let differ () = note path ("differ: " ^ path) in
    if first.st_kind <> second.st_kind then differ ()
    else match first.st_kind with
      | S_DIR -> directories (path ^ "/") a b
      | S_REG ->
          if first.st_perm land 0o100 <> second.st_perm land 0o100
             || first.st_size <> second.st_size || not (same_bytes a b)
          then differ ()
      | S_LNK ->
          let target file = on file (fun () -> Unix.readlink file) in
          if target a <> target b then differ ()
      | S_CHR | S_BLK | S_FIFO | S_SOCK -> ()
  in
  let top path =
    let path = last path in
    match lstat path with
    | None -> refuse path ENOENT
    | Some stats -> if stats.st_kind <> S_DIR then refuse path ENOTDIR; path
  in
  let a = top a in
  let b = top b in
  directories "" a b;
  match List.sort compare !differences with
  | [] -> print_string "same\n"
  | differences -> List.iter (fun (_, text) -> print_string (text ^ "\n")) differences

let alive file =
  (* A number and its line feed fit many times. *)
  let text =
    on file (fun () ->
      let fd = Unix.openfile file [O_RDONLY; O_CLOEXEC] 0 in
      Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
        let bytes = Bytes.create 64 in
        Bytes.sub_string bytes 0 (Unix.read fd bytes 0 (Bytes.length bytes))))
  in
  match int_of_string_opt (String.trim text) with
  | Some pid when pid > 0 && text = string_of_int pid ^ "\n" ->
      print_string (if Box_process.alive pid then "alive\n" else "gone\n")
  | _ -> refuse file EINVAL
