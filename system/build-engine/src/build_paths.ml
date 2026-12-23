open Common

(* Resolve existing ancestor symlinks, including when the final path does
   not exist. Do not let a lexical alias put build state in the workspace. *)
let prospective p =
  let rec loop p =
    match stat_opt p with
    | Some _ -> Unix.realpath p
    | None ->
        let parent = Filename.dirname p in
        if parent = p then p else
          let parent = loop parent in
          match Filename.basename p with
          | "." -> parent | ".." -> Filename.dirname parent | part -> parent / part
  in loop p

let resolve code p =
  try prospective p with Unix.Unix_error (err, _, _) -> fail code "%s: %s" p (Unix.error_message err)

let must_be_new p = if Option.is_some (stat_opt p) then fail "usage" "%s already exists" p

let contains parent child =
  child = parent || String.starts_with ~prefix:(if parent = "/" then "/" else parent ^ "/") child

(* [given] is the path as the command line has it, [path] where it leads. *)
let outside root given path =
  if contains root path then fail "usage" "%s must lie outside the workspace" given

let build_path root p =
  let path = resolve "usage" p in
  outside root p path;
  path

let overlap a b = contains a b || contains b a

let separate (option, path) (other, protected) =
  if overlap path protected then fail "usage" "%s %s overlaps %s %s" option path other protected

let check_scratch code scratch protected trace =
  let trace = resolve code trace in
  let paths = ("--trace", trace) :: ("--trace directory", Filename.dirname trace) ::
    List.map (fun (option, path) -> option, resolve code path) protected in
  List.iter (fun (option, path) ->
      if overlap scratch path then
        fail code "--scratch %s overlaps %s %s" scratch option path) paths
