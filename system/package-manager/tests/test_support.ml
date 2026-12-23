let failures = ref 0

let test name run =
  match run () with
  | () -> Printf.printf "PASS %s\n%!" name
  | exception failure ->
    incr failures;
    Printf.eprintf "FAIL %s: %s\n%!" name (Printexc.to_string failure)

let finish () = if !failures <> 0 then exit 1
let check description holds = if not holds then failwith description

let text expected actual =
  if expected <> actual then failwith (Printf.sprintf "expected %S, got %S" expected actual)

let ok = function Ok result -> result | Error message -> failwith message
let refuses expected = function
  | Error message -> text expected message
  | Ok _ -> failwith ("accepted: expected " ^ expected)

let read path = In_channel.with_open_bin path In_channel.input_all
let write path contents = Out_channel.with_open_bin path (fun out -> output_string out contents)
let ( / ) = Filename.concat

let rec remove path =
  match (Unix.lstat path).Unix.st_kind with
  | Unix.S_DIR ->
    Unix.chmod path 0o700;
    Array.iter (fun name -> remove (path / name)) (Sys.readdir path);
    Unix.rmdir path
  | _ -> Unix.unlink path

let temporary name run =
  let path = Filename.temp_file ~temp_dir:(Sys.getcwd ()) name ".test" in
  Unix.unlink path;
  Unix.mkdir path 0o700;
  Fun.protect ~finally:(fun () -> remove path) (fun () -> run path)

let create_store path = Store.create path ~layout_version:1l ~algorithm:"b3" ~encoding:"none"
let node_text r = Cas_ref.any_text (Cas_ref.Node r)
let tree_ref r = Cas_ref.Tree r
let node_ref r = Cas_ref.Node r

let object_path store reference =
  match String.split_on_char ',' (Cas_ref.any_text reference) with
  | [kind; _; id] -> store / "objects" / kind / String.sub id 3 2 / id
  | _ -> assert false

let u8 tag = String.make 1 (Char.chr tag)
let u32 size = String.init 4 (fun i -> Char.chr ((size lsr (8 * i)) land 255))
let str bytes = u32 (String.length bytes) ^ bytes
let list encode items = u32 (List.length items) ^ String.concat "" (List.map encode items)
