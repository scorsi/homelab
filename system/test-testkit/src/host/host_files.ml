external entries : string -> string list = "hlab_testkit_entries"

type kind = File | Directory | Link of string | Fifo | Socket | Device
type entry = { path : string; kind : kind; mode : int; size : int }

let names directory =
  try entries directory
  with Sys_error message -> raise (Sys_error (directory ^ ": " ^ message))

let list root =
  let rec below prefix directory =
    List.concat_map (fun name ->
      let path = prefix ^ name and full = Filename.concat directory name in
      let stats = Unix.LargeFile.lstat full in
      let entry kind =
        { path; kind; mode = stats.st_perm; size = Int64.to_int stats.st_size } in
      match stats.st_kind with
      | S_DIR -> entry Directory :: below (path ^ "/") full
      | S_REG -> [entry File]
      | S_LNK -> [entry (Link (Unix.readlink full))]
      | S_FIFO -> [entry Fifo]
      | S_SOCK -> [entry Socket]
      | S_CHR | S_BLK -> [entry Device])
      (names directory)
  in
  List.sort (fun a b -> String.compare a.path b.path) (below "" root)

let paths =
  List.map (fun entry -> if entry.kind = Directory then entry.path ^ "/" else entry.path)

type difference = { missing : string list; extra : string list }

let difference ~expected ~seen =
  let rec walk missing extra = function
    | [], [] -> { missing = List.rev missing; extra = List.rev extra }
    | path :: rest, [] -> walk (path :: missing) extra (rest, [])
    | [], path :: rest -> walk missing (path :: extra) ([], rest)
    | (path :: rest as expected), (found :: others as seen) ->
        let order = String.compare path found in
        if order = 0 then walk missing extra (rest, others)
        else if order < 0 then walk (path :: missing) extra (rest, seen)
        else walk missing (found :: extra) (expected, others)
  in
  walk [] [] (List.sort String.compare expected, List.sort String.compare seen)
