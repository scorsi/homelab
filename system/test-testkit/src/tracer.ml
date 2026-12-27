(* The command line of the tracer (docs/tracer.md, "Command line"). *)

let usage =
  "usage: tracer --output FILE [--calls NAME,NAME...] [--writing-opens] [--bytes N] [--rule RULE]...\n\
  \              [--control] -- PROGRAM [ARGUMENT...]"

type options = {
  output : string option;
  calls : string list option;
  writing_opens : bool;
  bytes : int option;
  rules : Reader.rule list;  (* the last first *)
  control : bool;
}

let once name = function
  | None -> ()
  | Some _ -> failwith (name ^ " is given twice")

let decimal text =
  match int_of_string_opt text with
  | Some n when String.for_all (fun c -> c >= '0' && c <= '9') text -> n
  | _ -> failwith ("not a decimal number: " ^ text)

let rec read options = function
  | "--output" :: file :: rest ->
    once "--output" options.output;
    read { options with output = Some file } rest
  | "--calls" :: names :: rest ->
    once "--calls" options.calls;
    read { options with calls = Some (String.split_on_char ',' names) } rest
  | "--writing-opens" :: rest ->
    if options.writing_opens then failwith "--writing-opens is given twice";
    read { options with writing_opens = true } rest
  | "--bytes" :: count :: rest ->
    once "--bytes" options.bytes;
    read { options with bytes = Some (decimal count) } rest
  | "--rule" :: rule :: rest ->
    read { options with rules = Reader.rule_of_text rule :: options.rules } rest
  | "--control" :: rest ->
    if options.control then failwith "--control is given twice";
    read { options with control = true } rest
  | "--" :: program :: arguments -> options, program, arguments
  | [] | [ "--" ] -> failwith "no program"
  | [ ("--output" | "--calls" | "--bytes" | "--rule") as name ] ->
    failwith (name ^ " has no value")
  | word :: _ -> failwith ("unknown argument: " ^ word)

let main words =
  let none =
    { output = None; calls = None; writing_opens = false; bytes = None; rules = []; control = false }
  in
  let options, program, arguments = read none words in
  match options.output with
  | None -> failwith "--output is required"
  | Some output ->
    let run = if options.writing_opens then Engine.run_writing_opens else Engine.run in
    run ~output ~calls:options.calls ~bytes:(Option.value ~default:0 options.bytes)
      ~rules:(List.rev options.rules)
      ~control:(if options.control then Some Unix.stdin else None) ~program ~arguments

let () =
  exit
    (try main (List.tl (Array.to_list Sys.argv))
     with Failure reason | Invalid_argument reason ->
       Printf.eprintf "tracer: %s\n%s\n" reason usage;
       2)
