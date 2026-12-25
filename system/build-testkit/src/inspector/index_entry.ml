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
  let position = ref (String.length header) in
  let take length =
    if length > String.length file - !position then refuse "truncated index entry";
    let bytes = String.sub file !position length in
    position := !position + length;
    bytes
  in
  let byte () = Char.code (take 1).[0] in
  let count () = Int32.to_int (String.get_int32_le (take 4) 0) land 0xffffffff in
  let key = take 32 in
  (* The count is not trusted: the file ends before an entry that is not there. *)
  let rec results remaining found =
    if remaining = 0 then List.rev found
    else
      let name = take (count ()) in
      let executable = byte () in
      let kind = byte () in
      let size = String.get_int64_le (take 8) 0 in
      let algorithm = byte () in
      let digest = take 32 in
      results (remaining - 1) ({ name; executable; kind; size; algorithm; digest } :: found)
  in
  let results = results (count ()) [] in
  let checksum = take 32 in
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
        if not (String.is_valid_utf_8 entry.name)
           || String.contains entry.name ' '
           || String.contains entry.name '\n'
        then not_one ();
        let mode =
          match entry.executable with 0 -> "plain" | 1 -> "executable" | _ -> not_one ()
        in
        Printf.sprintf "output %s %s %s" entry.name mode reference)
      results references
  in
  Printf.printf "key %s\n" (hex key);
  List.iter print_endline lines;
  Printf.printf "checksum %s\n" (hex checksum)
