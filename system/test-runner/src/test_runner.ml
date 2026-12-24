module B = Sexp_budget
module D = Test_declaration
module E = Sexp_eval
module R = Test_report
module S = Test_statement
module V = Sexp_value

let ( / ) = Filename.concat
let inputs = "../in"
let outputs = "../out"

(* Files *)

(* A system call is made again when a signal, that of the soft deadline, interrupted it. *)
let rec uninterrupted call =
  try call () with Unix.Unix_error (Unix.EINTR, _, _) -> uninterrupted call

(* The bytes of a file, as many as [admit] says of its size. *)
let read_file path ~admit =
  let file = uninterrupted (fun () -> Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  Fun.protect ~finally:(fun () -> Unix.close file) (fun () ->
      let { Unix.st_kind; st_size; _ } = Unix.fstat file in
      if st_kind = Unix.S_DIR then raise (Unix.Unix_error (Unix.EISDIR, "read", path));
      let length = admit st_size in
      uninterrupted (fun () -> Test_linux.read_at file ~offset:0 ~length))

let create path flags =
  uninterrupted (fun () ->
      Unix.openfile path (Unix.O_CREAT :: Unix.O_EXCL :: Unix.O_CLOEXEC :: flags) 0o600)

(* The evaluation *)

let resolver ~inputs budget =
  let find name =
    let absent path = Error (Printf.sprintf "no file %s among the inputs of the run" path) in
    (* A name that is no namespace name of the formats has no file: none is looked for. *)
    if not (D.is_namespace_name name) then
      absent ("modules/" ^ String.map (function '.' -> '/' | c -> c) name ^ ".sexp")
    else
      let source = D.module_path name in
      match
        read_file (inputs / source) ~admit:(fun size ->
            B.reserve budget (float_of_int size);
            size)
      with
      | bytes -> Ok { E.source; bytes; exports = V.Map.empty }
      | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> absent source
      | exception Unix.Unix_error (code, _, _) -> Error (source ^ ": " ^ Unix.error_message code) in
  { E.find; visible = (fun ~requirer:_ ~required:_ -> Ok ()) }

(* What is read of a definition is small: this budget never runs out. *)
let unlimited =
  B.start ~now:(fun () -> 0.) ~time_ms:infinity ~memory_bytes:infinity ~max_depth:max_int

let stated (definition : E.definition) name =
  Option.bind definition.metadata
    (V.Map.find unlimited (V.Keyword { V.namespace = None; name }))

let parameters definition =
  match stated definition "arglists" with
  | Some (V.List (V.Vector (items, _) :: _, _)) ->
      List.map (Sexp_printer.to_string unlimited) (V.Vector.to_list unlimited items)
  | _ -> []

(* Texts *)

(* The longest prefix of whole characters that has at most [most] bytes. *)
let prefix text most =
  let rec boundary at =
    if at > 0 && Char.code text.[at] land 0xc0 = 0x80 then boundary (at - 1) else at in
  if String.length text <= most then text else String.sub text 0 (boundary most)

(* An exception or a backend may show a name of the system, which need not be text. *)
let readable text =
  if String.is_valid_utf_8 text then text
  else String.map (fun c -> if c < '\x80' then c else '?') text

let reason text =
  let text = String.map (fun c -> if c < ' ' || c = '\x7f' then ' ' else c) (readable text) in
  if String.length text <= 4000 then text else prefix text 3997 ^ "\u{2026}"

let located (location : V.location option) =
  match location with
  | Some { V.source; line; column } -> Printf.sprintf "%s:%d:%d: " source line column
  | None -> ""

let category (error : V.error) = Sexp_printer.to_string unlimited (V.Keyword error.category)

(* How a run ended *)

exception Refused of string

(* A file that has to be written cannot be: its path and the system's message. *)
exception Unreportable of string * string

type ending =
  | Refusal of string
  | Lost of { environment : string; start : int; diagnostic : string }
  | Broken of string
  | Cancelled
  | Exhausted of B.kind
  | Uncaught of V.error
  | Returned

let report_path = outputs / "report"

let reporting path write =
  try write ()
  with Unix.Unix_error (code, _, _) -> raise (Unreportable (path, Unix.error_message code))

let give_up path message =
  prerr_endline (Printf.sprintf "error report %s: %s" path message);
  exit 2

(* Whatever ends a run, wherever it comes from. The budget may end it before the load: creating an
   evaluation works under it. *)
let guarded work =
  match work () with
  | value -> Ok value
  | exception (Unreportable _ as failure) -> raise failure
  | exception Refused text -> Error (Refusal text)
  | exception B.Cancelled -> Error Cancelled
  | exception B.Exhausted kind -> Error (Exhausted kind)
  | exception Test_native.Lost { environment; start; diagnostic } ->
      Error (Lost {environment; start; diagnostic})
  | exception defect -> Error (Broken (readable (Printexc.to_string defect)))

let refuse fmt = Printf.ksprintf (fun text -> raise (Refused text)) fmt

(* The soft deadline *)

type deadline = {
  soft_ms : int;
  now : unit -> int;
  mutable session : Test_native.session option;
  mutable early : bool;  (* it came before there was a session to tell *)
  mutable over : bool;  (* what it bounds has ended *)
}

let came deadline =
  deadline.early || Option.fold ~none:false ~some:Test_native.soft_deadline_came deadline.session

let tell deadline =
  if not deadline.over then
    match deadline.session with
    | Some session -> reporting report_path (fun () -> Test_native.soft_deadline session)
    | None -> deadline.early <- true

let set_timer seconds =
  ignore (Unix.setitimer Unix.ITIMER_REAL { Unix.it_interval = 0.; it_value = seconds })

let arm deadline =
  (* What the handler would raise could pass through a backend, which may take it for a failure of
     its own: a report that cannot be written ends the runner here. *)
  let ring _ = try tell deadline with Unreportable (path, message) -> give_up path message in
  Sys.set_signal Sys.sigalrm (Sys.Signal_handle ring);
  (* A timer of no time is none. It rings a little late, never before the clock has the time. *)
  let left = float_of_int (deadline.soft_ms - deadline.now ()) /. 1000. in
  set_timer (Float.max 0. left +. 0.0001)

(* The clock decides, when the signal has not been seen yet. *)
let look deadline = if deadline.early || deadline.now () >= deadline.soft_ms then tell deadline

(* The sequence *)

let make_directory path =
  match uninterrupted (fun () -> Unix.mkdir path 0o700) with
  | () -> ()
  | exception Unix.Unix_error (code, _, _) ->
      refuse "mkdir %s: %s" (readable path) (Unix.error_message code)

(* The backend, open, and the directory where a session stages what a start receives. *)
let open_backend (backend : Test_backend.t) (declaration : D.t) ~hidden =
  let work = Unix.getcwd () in
  let run = Filename.dirname work in
  let directory = work / "backend" and staging = work / "staging" in
  make_directory directory;
  make_directory staging;
  let contents_of name =
    let path = run / "in" / "environments" / name in
    match Unix.lstat path with
    | { Unix.st_kind = Unix.S_DIR; _ } -> Some (name, path)
    | _ | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None in
  let contents = List.filter_map contents_of declaration.environments in
  let context =
    { Test_backend.run; directory; hidden;
      contents = (fun name -> List.assoc_opt name contents) } in
  match backend.open_ context with
  | Ok opened -> opened, staging
  | Error text -> refuse "backend %s: %s" backend.name (readable text)

let find_test evaluation (declaration : D.t) =
  let namespace = declaration.namespace and name = declaration.test in
  match E.definition evaluation ~namespace name with
  | None -> refuse "%s defines no %s" namespace name
  | Some definition ->
      (match stated definition "test" with
       | Some (V.Bool true) -> ()
       | Some _ | None -> refuse "%s/%s is not a test" namespace name);
      let procedure =
        match definition.value with
        | Some (V.Function _ as procedure) -> procedure
        | Some _ | None -> refuse "%s/%s is not a function" namespace name in
      let handed parameter =
        match parameter with
        | "log" -> Test_native.log
        | "clock" -> Test_native.clock
        | name when List.mem name declaration.environments ->
            fun session -> Test_native.environment session name
        | other -> refuse "%s/%s: nothing is handed for the parameter %s" namespace name other in
      procedure, List.map handed (parameters definition)

let run_test (declaration : D.t) deadline ~hidden ~backend ~report ~streams =
  let opened, staging = open_backend backend declaration ~hidden in
  let { D.processor_ms; memory_bytes; depth } = declaration.limits in
  let budget =
    B.start ~now:Sys.time ~time_ms:(float_of_int processor_ms)
      ~memory_bytes:(float_of_int memory_bytes) ~max_depth:depth in
  let session =
    Test_native.session ~budget ~opened ~report ~now:deadline.now
      ~soft_deadline_ms:deadline.soft_ms ~grace_ms:declaration.grace_ms ~staging ~streams in
  deadline.session <- Some session;
  look deadline;
  (* A name of one part is no namespace name of a declaration. *)
  let evaluation =
    E.create budget ~namespace:"runner"
      { E.resolver = resolver ~inputs budget;
        interfaces = [Sexp_kernel.interface; Test_native.interface] } in
  let loaded = E.load evaluation declaration.namespace in
  look deadline;
  match loaded with
  | E.Cancelled -> Cancelled
  | E.Limit kind -> Exhausted kind
  | E.Reader_refusal { location; message } ->
      refuse "%sreader refusal: %s" (located (Some location)) message
  | E.Analysis_refusal { location; message; _ } ->
      refuse "%sanalysis refusal: %s" (located (Some location)) message
  | E.Load_refusal { location; message } -> refuse "%sload refusal: %s" (located location) message
  | E.Error error ->
      refuse "%serror %s: %s" (located error.location) (category error) error.message
  | E.Value _ ->
      let procedure, handed = find_test evaluation declaration in
      let arguments = List.map (fun hand -> hand session) handed in
      reporting report_path (fun () -> R.write report R.Called);
      match E.apply evaluation procedure arguments with
      | _ -> Returned
      | exception E.Raised error -> Uncaught error

(* The events of an ending *)

let max_frames = 64
let max_causes = 8

(* The printing of a map, as far as a report may show it: what a value shares is printed each time,
   and its whole printing has no bound. The clock of the budget stops the printer. *)
let print_data =
  let enough = 8192 in
  let printed = Buffer.create enough in
  let now () = if Buffer.length printed > enough then 1. else 0. in
  let budget =
    B.start ~now ~time_ms:500. ~memory_bytes:infinity ~max_depth:max_int in
  fun data ->
    Buffer.clear printed;
    match Sexp_printer.print budget printed (V.Map (data, V.no_annotation)) with
    | () -> Buffer.contents printed
    | exception B.Exhausted _ -> prefix (Buffer.contents printed) enough

let place = Option.map (fun { V.source; line; column } -> source, line, column)

let rec split_at count = function
  | x :: more when count > 0 ->
      let first, rest = split_at (count - 1) more in
      x :: first, rest
  | rest -> [], rest

let rec causes (error : V.error) =
  match error.cause with Some cause -> cause :: causes cause | None -> []

let error_events (error : V.error) =
  let frame { V.kind; label; site } =
    let kind = match kind with V.Call -> R.Call | V.Expansion -> R.Expansion in
    R.Frame {kind; label; site = place site} in
  let omitted event = function [] -> [] | rest -> [event (List.length rest)] in
  let trace (error : V.error) =
    let shown, rest = split_at max_frames error.trace in
    List.map frame shown @ omitted (fun count -> R.Frames_omitted count) rest in
  let cause (error : V.error) =
    R.Cause
      {category = category error; message = error.message; data = print_data error.data;
       place = place error.location}
    :: trace error in
  let shown, rest = split_at max_causes (causes error) in
  R.Error_event
    {category = category error; message = error.message; data = print_data error.data;
     place = place error.location}
  :: trace error
  @ List.concat_map cause shown
  @ omitted (fun count -> R.Causes_omitted count) rest

let limit = function
  | B.Time -> R.Time, "time"
  | B.Memory -> R.Memory, "memory"
  | B.Depth -> R.Depth, "depth"
  | B.Grace -> R.Grace, "grace"

(* A lost environment was written when it was lost, and a cancellation when it was asked for. *)
let events = function
  | Refusal text -> [R.Refused text]
  | Broken text -> [R.Defect text]
  | Exhausted kind -> [R.Limit (fst (limit kind))]
  | Uncaught error -> error_events error
  | Returned -> [R.Returned_event]
  | Lost _ | Cancelled -> []

(* The class of an ending and its reason, [late] being the soft deadline when it came. *)
let classify ending ~late =
  match ending, late with
  | Refusal text, _ -> S.Infrastructure_error, Some ("before the test: " ^ text)
  | Lost { environment; start; diagnostic }, _ ->
      ( S.Infrastructure_error,
        Some (Printf.sprintf "environment %s#%d was lost: %s" environment start diagnostic) )
  | Broken text, _ -> S.Infrastructure_error, Some ("defect: " ^ text)
  | _, Some ms -> S.Timeout, Some (Printf.sprintf "the soft deadline of %d ms was reached" ms)
  | Exhausted kind, None ->
      ( S.Infrastructure_error,
        Some (Printf.sprintf "the evaluation exhausted its %s limit" (snd (limit kind))) )
  | Uncaught error, None -> S.Failure, Some error.message
  | Returned, None -> S.Pass, None
  | Cancelled, None -> invalid_arg "Test_runner: a cancellation that nothing asked for"

let state class_ why =
  (* An error may have an empty message, and a statement has no empty reason. *)
  let reason = match Option.map reason why with Some "" -> None | reason -> reason in
  let bytes = S.print { S.class_; reason } in
  let hidden = outputs / ".statement" and path = outputs / "statement" in
  reporting hidden (fun () ->
      let file = create hidden [Unix.O_WRONLY] in
      ignore (uninterrupted (fun () -> Unix.write_substring file bytes 0 (String.length bytes)));
      Unix.close file);
  reporting path (fun () -> Unix.rename hidden path)

let reported_class = function
  | S.Pass -> R.Pass
  | S.Failure -> R.Failure
  | S.Infrastructure_error -> R.Infrastructure_error
  | S.Timeout -> R.Timeout

(* What the declaration and the host paths say, and the backend. *)
let prepare backends =
  let read name most parse =
    match read_file (inputs / name) ~admit:(fun _ -> most + 1) with
    | bytes ->
        (match parse bytes with Ok value -> value | Error message -> refuse "%s: %s" name message)
    | exception Unix.Unix_error (code, _, _) -> refuse "%s: %s" name (Unix.error_message code) in
  let declaration = read "declaration.sexp" D.max_length D.read in
  let hidden = read "host-paths" D.max_host_paths_length D.read_host_paths in
  let named (backend : Test_backend.t) = backend.name = declaration.backend in
  match List.find_opt named backends with
  | Some backend -> declaration, hidden, backend
  | None ->
      let names = List.map (fun (backend : Test_backend.t) -> backend.name) backends in
      refuse "backend \"%s\" is not in this runner, which has: %s" declaration.backend
        (String.concat ", " (List.sort String.compare names))

let execute backends =
  let started = Test_linux.monotonic_time () in
  let now () = int_of_float ((Test_linux.monotonic_time () -. started) *. 1000.) in
  let report =
    reporting report_path (fun () ->
        R.create (create report_path [Unix.O_WRONLY; Unix.O_APPEND]) ~now) in
  let write event = reporting report_path (fun () -> R.write report event) in
  let conclude ending ~late ~revoke =
    List.iter write (events ending);
    revoke ();
    let class_, why = classify ending ~late in
    write (R.End_of_run (reported_class class_));
    state class_ why;
    class_ in
  match guarded (fun () -> prepare backends) with
  | Error ending -> conclude ending ~late:None ~revoke:ignore
  | Ok (declaration, hidden, backend) ->
      let stream name extension =
        let path = outputs / Printf.sprintf "environment-%s.%s" name extension in
        reporting path (fun () -> create path [Unix.O_RDWR; Unix.O_APPEND]) in
      let streams =
        List.map
          (fun name ->
            let stdout = stream name "stdout" in
            name, (stdout, stream name "stderr"))
          declaration.environments in
      let { D.scenario; namespace; test; _ } = declaration in
      write (R.Start_of_run {scenario; namespace; test; backend = declaration.backend});
      let deadline =
        {soft_ms = declaration.soft_deadline_ms; now; session = None; early = false;
         over = false} in
      arm deadline;
      let ending =
        guarded (fun () ->
            run_test declaration deadline ~hidden ~backend ~report
              ~streams:(fun name -> List.assoc name streams)) in
      (* How a lost environment ended the run is written already. *)
      (match ending with Error (Lost _) -> () | _ -> look deadline);
      deadline.over <- true;
      set_timer 0.;
      (* There was no session to write it: the backend was not opened. *)
      if deadline.early && Option.is_none deadline.session then write R.Soft_deadline;
      conclude (Result.fold ~ok:Fun.id ~error:Fun.id ending)
        ~late:(if came deadline then Some deadline.soft_ms else None)
        ~revoke:(fun () -> Option.iter Test_native.revoke_all deadline.session)

let main ~backends arguments =
  Result.iter_error
    (fun message -> invalid_arg ("Test_runner.main: " ^ message))
    (Test_backend.check backends);
  if arguments <> [] then begin
    prerr_endline "error usage the runner takes no argument";
    exit 2
  end;
  match execute backends with
  | class_ -> exit (S.exit_status class_)
  | exception Unreportable (path, message) -> give_up path message
