(* The inspector: it says what it sees in files, for an environment that has no tool to look at
   bytes, and judges nothing. This is its command line; each family of verbs is a module of
   inspector/. *)

let usage () =
  prerr_string
    "inspector same FILE FILE\n\
     inspector elf FILE\n\
     inspector find NEEDLE... -- FILE...\n\
     inspector index-entry FILE\n\
     inspector data FILE\n\
     inspector definitions FILE\n";
  exit 2

let rec split_needles needles = function
  | "--" :: files -> (List.rev needles, files)
  | needle :: rest -> split_needles (needle :: needles) rest
  | [] -> usage ()

let () =
  try
    match List.tl (Array.to_list Sys.argv) with
    | [ "same"; first; second ] -> Files.same first second
    | [ "elf"; path ] -> Files.elf path
    | "find" :: rest ->
        let needles, files = split_needles [] rest in
        if needles = [] || files = [] || List.mem "" needles then usage ();
        Files.find needles files
    | [ "index-entry"; path ] -> Index_entry.index_entry path
    | [ "data"; path ] -> Data.data path
    | [ "definitions"; path ] -> Definitions.definitions path
    | _ -> usage ()
  with Files.Failed (path, message) ->
    Printf.eprintf "inspector: %s: %s\n" path message;
    exit 1
