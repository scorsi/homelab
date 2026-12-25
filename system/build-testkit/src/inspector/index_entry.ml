(* An entry of the build engine's action index, read from the document that gives its layout,
   system/build-engine/docs/formats.md, "Index entry", with no source of the engine. *)

type entry = { name : string; executable : int; kind : int; size : int64; algorithm : int;
               digest : string }

let header = "HBLD\004\001"

let hex bytes =
  String.concat ""
    (List.map (fun byte -> Printf.sprintf "%02x" (Char.code byte))
       (List.of_seq (String.to_seq bytes)))

(* The text form of a reference, from its tags; no other tag is defined. *)
let kind_name = function 1 -> Some "blob" | 2 -> Some "tree" | 3 -> Some "node" | _ -> None
let algorithm_name = function 1 -> Some "b3" | _ -> None

let index_entry path =
  let file = Files.read path in
  let refuse message = raise (Files.Failed (path, message)) in
  let not_one () = refuse "not an index entry" in
  if not (String.starts_with ~prefix:header file) then not_one ();
  (* The refusals have an order, and the first that applies is given. A defect of a name or of
     an executable byte comes before every other one, so it is noted where the field is read
     and the file is read on, as far as it goes. *)
  let foreign = ref false and truncated = ref false in
  let position = ref (String.length header) in
  let take length =
    if length > String.length file - !position then raise Exit;
    let bytes = String.sub file !position length in
    position := !position + length;
    bytes
  in
  let byte () = Char.code (take 1).[0] in
  let count () = Int32.to_int (String.get_int32_le (take 4) 0) land 0xffffffff in
  (* The count is not trusted: the file ends before an entry that is not there. *)
  let rec results remaining found =
    if remaining = 0 then List.rev found
    else
      let name = take (count ()) in
      if not (String.is_valid_utf_8 name)
         || String.contains name ' '
         || String.contains name '\n'
      then foreign := true;
      let executable = byte () in
      if executable > 1 then foreign := true;
      let kind = byte () in
      let size = String.get_int64_le (take 8) 0 in
      let algorithm = byte () in
      let digest = take 32 in
      results (remaining - 1) ({ name; executable; kind; size; algorithm; digest } :: found)
  in
  let key, results, checksum =
    try
      let key = take 32 in
      let results = results (count ()) [] in
      (key, results, take 32)
    with Exit ->
      truncated := true;
      ("", [], "")
  in
  if !foreign then not_one ();
  if !truncated then refuse "truncated index entry";
  if !position <> String.length file then refuse "unused bytes";
  let rec ordered = function
    | first :: (second :: _ as rest) ->
        String.compare first.name second.name < 0 && ordered rest
    | _ -> true
  in
  if not (ordered results) then refuse "outputs out of order";
  let references =
    List.map
      (fun entry ->
        match (kind_name entry.kind, algorithm_name entry.algorithm) with
        | Some kind, Some algorithm ->
            Printf.sprintf "%s,%Lu,%s:%s" kind entry.size algorithm (hex entry.digest)
        | _ -> refuse "invalid reference")
      results
  in
  let lines =
    List.map2
      (fun entry reference ->
        let mode = if entry.executable = 1 then "executable" else "plain" in
        Printf.sprintf "output %s %s %s" entry.name mode reference)
      results references
  in
  Printf.printf "key %s\n" (hex key);
  List.iter print_endline lines;
  Printf.printf "checksum %s\n" (hex checksum)
