(* The suite [vectors] (docs/checks.md): the encoders of the binary vectors make the committed
   files again, byte for byte. *)

let read path = In_channel.with_open_bin path In_channel.input_all
let write path bytes =
  Out_channel.with_open_bin path (fun channel -> Out_channel.output_string channel bytes)

(* The 32 bytes of the BLAKE3 digest of [bytes], asked of the store's test tool, whose
   hash-blob prints "b3:" and 64 lowercase hexadecimal digits. *)
let digest tool directory bytes =
  let input = Filename.concat directory "hash.in" in
  let output = Filename.concat directory "hash.out" in
  write input bytes;
  let source = Unix.openfile input [O_RDONLY; O_CLOEXEC] 0 in
  let status =
    Fun.protect ~finally:(fun () -> Unix.close source) @@ fun () ->
    let sink = Unix.openfile output [O_WRONLY; O_CREAT; O_TRUNC; O_CLOEXEC] 0o600 in
    Fun.protect ~finally:(fun () -> Unix.close sink) @@ fun () ->
    let pid = Unix.create_process_env tool [| tool; "hash-blob" |] [||] source sink Unix.stderr in
    snd (Unix.waitpid [] pid)
  in
  let answer = read output in
  let fail seen =
    Suite.fail ~expected:"a digest from hash-blob of the store's test tool" ~seen ~evidence:output
  in
  if status <> WEXITED 0 then fail "a failure of the tool";
  let nibble = function
    | '0' .. '9' as c -> Char.code c - Char.code '0'
    | 'a' .. 'f' as c -> Char.code c - Char.code 'a' + 10
    | _ -> fail "another answer"
  in
  if String.length answer <> 68 || String.sub answer 0 3 <> "b3:" || answer.[67] <> '\n' then
    fail "another answer";
  String.init 32 (fun i ->
    Char.chr (16 * nibble answer.[3 + 2 * i] + nibble answer.[4 + 2 * i]))

(* One vector on each line, fields separated by one tab, sorted by name. *)
let file (rows : Vectors_layout.row list) =
  let rows = List.sort (fun (a, _) (b, _) -> String.compare a b) rows in
  String.concat "" (List.map (fun (name, fields) -> String.concat "\t" (name :: fields) ^ "\n") rows)

let name_of line = List.hd (String.split_on_char '\t' line)

(* The first line by which the two files differ, named by its vector. *)
let compare_files ~committed ~made =
  let expected = read committed and seen = read made in
  if expected <> seen then begin
    let rec first number = function
      | a :: rest, b :: others when a = b -> first (number + 1) (rest, others)
      | a :: _, b :: _ ->
          let vector =
            if name_of a = name_of b then name_of a
            else Printf.sprintf "%s, which the encoder names %s" (name_of a) (name_of b)
          in
          number, vector
      | a :: _, [] -> number, name_of a
      | [], b :: _ -> number, name_of b
      | [], [] -> assert false
    in
    let number, vector =
      first 1 (String.split_on_char '\n' expected, String.split_on_char '\n' seen)
    in
    Suite.fail
      ~expected:(Printf.sprintf "the bytes of %s" committed)
      ~seen:(Printf.sprintf "another line %d, vector %s" number vector)
      ~evidence:made
  end

let files =
  [ "test-engine", "key.tsv", (fun digest -> Vectors_key.accepted digest);
    "test-engine", "key-refused.tsv", (fun _ -> Vectors_key.refused ());
    "test-engine", "pass-entry.tsv", Vectors_pass.accepted;
    "test-engine", "pass-entry-refused.tsv", Vectors_pass.refused;
    "test-runner", "host-paths-accepted.tsv", (fun _ -> Vectors_host_paths.accepted ());
    "test-runner", "host-paths-refused.tsv", (fun _ -> Vectors_host_paths.refused ()) ]

let cases tool sources =
  List.map (fun (project, name, rows) : Suite.case ->
    { name = name ^ " matches fresh generation";
      run = fun ~shared:_ directory ->
        let made = Filename.concat directory name in
        write made (file (rows (digest tool directory)));
        let committed =
          List.fold_left Filename.concat sources [project; "tests"; "vectors"; name]
        in
        compare_files ~committed ~made }) files

let suite : Suite.t =
  { name = "vectors";
    arguments = ["CAS-TEST-TOOL"; "SOURCES"];
    cases = function
      | [tool; sources] -> cases tool sources
      | _ -> invalid_arg "vectors takes two arguments" }
