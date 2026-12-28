type case = { name : string; run : shared:string -> string -> unit }
type t = { name : string; arguments : string list; cases : string list -> case list }

exception Failed of string

let () = Printexc.register_printer (function Failed reason -> Some reason | _ -> None)

let fail ~expected ~seen ~evidence =
  raise (Failed (Printf.sprintf "expected %s, saw %s; evidence: %s" expected seen evidence))

external entries : string -> string list = "hlab_testkit_entries"

(* A case may leave a directory that its owner cannot search or write. No link is followed. *)
(* Of the tree [name] in the directory [parent]. It crosses no mount. *)
external remove : string -> string -> unit = "hlab_testkit_remove"

let synopsis suite =
  String.concat " " (("checks " ^ suite.name) :: suite.arguments @ ["WORK"; "[CASE...]"])

let usage suites message =
  Printf.eprintf "checks: %s\nusage:\n" message;
  List.iter (fun (suite, _) -> Printf.eprintf "  %s\n" (synopsis suite)) suites;
  2

(* The name of a case's directory: a name of the documents may hold a slash. *)
let directory_name name =
  let buffer = Buffer.create (String.length name) in
  String.iter (function
    | '%' -> Buffer.add_string buffer "%25"
    | '/' -> Buffer.add_string buffer "%2F"
    | c -> Buffer.add_char buffer c) name;
  Buffer.contents buffer

let message = function
  | Failed text -> text
  | Unix.Unix_error (error, call, argument) ->
      Printf.sprintf "Unix_error: %s %s: %s" call argument (Unix.error_message error)
  | exception_ -> Printexc.to_string exception_

let run_case work shared (case : case) =
  let directory = Filename.concat work (directory_name case.name) in
  let passed =
    try
      Unix.mkdir directory 0o700;
      case.run ~shared directory;
      true
    with exception_ ->
      Printf.eprintf "%s: %s\n%!" case.name (message exception_);
      false
  in
  Printf.printf "%s %s\n%!" (if passed then "PASS" else "FAIL") case.name;
  passed

let run_cases work cases =
  let shared = Filename.concat work "shared" in
  Unix.mkdir shared 0o700;
  let passed = List.length (List.filter Fun.id (List.map (run_case work shared) cases)) in
  let failed = List.length cases - passed in
  Printf.printf "%d passed, %d failed\n%!" passed failed;
  if failed > 0 then begin
    Printf.eprintf "evidence: %s\n%!" work;
    1
  end else
    try remove (Filename.dirname work) (Filename.basename work); 0
    with Unix.Unix_error (error, call, path) ->
      let call = if path = "" then call else call ^ " " ^ path in
      Printf.eprintf "checks: cannot remove the work directory: %s: %s\nevidence: %s\n%!" call
        (Unix.error_message error) work;
      1

let split count list =
  if List.length list < count then None
  else Some (List.filteri (fun i _ -> i < count) list, List.filteri (fun i _ -> i >= count) list)

let run suites (suite, number) rest =
  match split (List.length suite.arguments + 1) rest with
  | None -> usage suites ("too few arguments for " ^ suite.name)
  | Some (paths, chosen) ->
      match List.find_opt Filename.is_relative paths with
      | Some path -> usage suites ("not an absolute path: " ^ path)
      | None ->
          let arguments = List.filteri (fun i _ -> i < List.length suite.arguments) paths in
          let work = List.nth paths (List.length suite.arguments) in
          let cases = suite.cases arguments in
          let known name = List.exists (fun (case : case) -> case.name = name) cases in
          match List.find_opt (fun name -> not (known name)) chosen with
          | Some name -> usage suites ("unknown case of " ^ suite.name ^ ": " ^ name)
          | None ->
              match Unix.mkdir work 0o700 with
              | exception Unix.Unix_error (error, _, _) ->
                  usage suites
                    (Printf.sprintf "cannot create %s: %s" work (Unix.error_message error))
              | () when cases = [] ->
                  (* A success would say that something was checked. A selection cannot come
                     here: a name that is chosen is a case of the suite. *)
                  Unix.rmdir work;
                  Printf.printf "0 passed, 0 failed\n%!";
                  Printf.eprintf "checks: %s ran no case\n%!" suite.name;
                  1
              | () when List.length cases <> number ->
                  (* A case that left the suite, or came to it, without its number. *)
                  Unix.rmdir work;
                  Printf.eprintf "checks: %s has %d cases, and its table says %d\n%!" suite.name
                    (List.length cases) number;
                  1
              | () ->
                  run_cases work
                    (if chosen = [] then cases
                     else List.filter (fun (case : case) -> List.mem case.name chosen) cases)

let main suites = function
  | [] -> usage suites "no suite"
  | name :: rest ->
      match List.find_opt (fun (suite, _) -> suite.name = name) suites with
      | None -> usage suites ("unknown suite: " ^ name)
      | Some suite ->
          try run suites suite rest
          with exception_ ->
            (* Not 2, which says that the command line is wrong. *)
            Printf.eprintf "checks: %s\n%!" (message exception_);
            1
