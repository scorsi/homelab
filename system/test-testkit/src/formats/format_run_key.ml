module B = Format_binary

type input =
  | File of { path : string; executable : bool; reference : B.reference }
  | Root of { path : string; packages : B.reference list }
  | Given of { path : string; reference : B.reference }

type t = {
  program : string;
  arguments : string list;
  environment : (string * string) list;
  deadline_ms : int;
  memory_bytes : int;
  states_class : bool;
  result_files : string list;
  inputs : input list;
}

let path_of = function File { path; _ } | Root { path; _ } | Given { path; _ } -> path

let number c =
  match B.number (B.u64 c) with Some n -> n | None -> B.refuse "number too large"

let flag c =
  match B.u8 c with 0 -> false | 1 -> true | _ -> B.refuse "invalid flag"

let reference kind c =
  B.reference kind ~large:"number too large" ~invalid:"invalid reference" (B.raw_reference c)

(* A list whose items follow one another strictly in the bytewise order of [field]. *)
let ordered c item ~field ~message =
  let previous = ref None in
  B.list c (fun c ->
      let follows value =
        (match !previous with
         | Some before when String.compare before value >= 0 -> B.refuse message
         | _ -> ());
        previous := Some value
      in
      item c (fun value -> follows (field value)))

let result_files c =
  ordered c ~field:Fun.id ~message:"result files are not in order" (fun c follows ->
      let name = B.bstr c in
      if not (String.is_valid_utf_8 name) then B.refuse "invalid UTF-8";
      follows name;
      name)

let inputs c =
  ordered c ~field:Fun.id ~message:"inputs are not in order" (fun c follows ->
      let tag = B.u8 c in
      if tag < 1 || tag > 3 then B.refuse (Printf.sprintf "unknown input tag %d" tag);
      let path = B.bstr c in
      follows path;
      match tag with
      | 1 ->
          let executable = flag c in
          File { path; executable; reference = reference B.Blob c }
      | 2 -> Root { path; packages = B.list c (reference B.Node) }
      | _ -> Given { path; reference = reference B.Blob c })

let variable c =
  let name = B.bstr c in
  let value = B.bstr c in
  (name, value)

let decode c =
  B.header c ~kind:1 ~version:B.run_version ~wrong:"not a run" ~unknown:"unknown run version";
  let program = B.bstr c in
  let arguments = B.list c B.bstr in
  let environment = B.list c variable in
  let deadline_ms = number c in
  let memory_bytes = number c in
  let states_class = flag c in
  let result_files = result_files c in
  let inputs = inputs c in
  let is_program = function
    | File { path; executable; _ } -> executable && path = program
    | Root _ | Given _ -> false
  in
  if not (List.exists is_program inputs) then B.refuse "program is not an executable input";
  let under root path = String.starts_with ~prefix:(root ^ "/") path in
  List.iter
    (function
      | Root { path = root; _ } ->
          if List.exists (fun input -> under root (path_of input)) inputs then
            B.refuse "an input lies under a root"
      | File _ | Given _ -> ())
    inputs;
  if B.remaining c > 0 then B.refuse "trailing bytes";
  {
    program; arguments; environment; deadline_ms; memory_bytes; states_class; result_files;
    inputs;
  }

let read bytes =
  match decode (B.cursor bytes) with
  | run -> Ok run
  | exception B.Refused message -> Error message

let add_reference b (r : B.reference) =
  if String.length r.digest <> 32 then invalid_arg "Format_run_key.write: digest";
  B.add_reference b r

let add_input b = function
  | File { path; executable; reference } ->
      B.add_u8 b 1;
      B.add_bstr b path;
      B.add_u8 b (Bool.to_int executable);
      add_reference b reference
  | Root { path; packages } ->
      B.add_u8 b 2;
      B.add_bstr b path;
      B.add_list b add_reference packages
  | Given { path; reference } ->
      B.add_u8 b 3;
      B.add_bstr b path;
      add_reference b reference

let write run =
  let b = Buffer.create 1024 in
  B.add_header b ~kind:1 ~version:B.run_version;
  B.add_bstr b run.program;
  B.add_list b B.add_bstr run.arguments;
  B.add_list b (fun b (name, value) -> B.add_bstr b name; B.add_bstr b value) run.environment;
  B.add_u64 b run.deadline_ms;
  B.add_u64 b run.memory_bytes;
  B.add_u8 b (Bool.to_int run.states_class);
  B.add_list b B.add_bstr run.result_files;
  B.add_list b add_input run.inputs;
  let bytes = Buffer.contents b in
  match read bytes with
  | Ok _ -> bytes
  | Error message -> invalid_arg ("Format_run_key.write: " ^ message)

let prefix = "homelab-test-run-key\000"

let key ~digest bytes = Format_text.hex (digest (prefix ^ bytes))
