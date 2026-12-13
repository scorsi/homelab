open Common
open Arguments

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

let build_path root p =
  let path =
    try prospective p with Unix.Unix_error (code, _, _) -> usage (p ^ ": " ^ Unix.error_message code)
  in
  if path = root || String.starts_with ~prefix:(if root = "/" then "/" else root ^ "/") path then
    usage (p ^ " must lie outside the workspace");
  path
