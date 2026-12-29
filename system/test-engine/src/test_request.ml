module C = Test_configuration
module P = Test_projects
module Plan = Test_plan
module R = Test_run

let ( / ) = Filename.concat

type outcome =
  | Hit
  | Ran of R.class_ * string option
  | Unavailable of string

(* Failures *)

(* What ends the request. *)
exception Failed of P.diagnostic

let diagnostic ?file code message =
  {P.code; file; location = None; message; chain = []}

let fail ?file code message = raise (Failed (diagnostic ?file code message))

(* The value of a module whose errors are a code and a text. *)
let succeed = function Ok value -> value | Error (code, text) -> fail code text

(* The value of [Test_work], whose errors are texts. *)
let held = function Ok value -> value | Error text -> fail "work" text

let rec uninterrupted call =
  try call () with Unix.Unix_error (Unix.EINTR, _, _) -> uninterrupted call

(* [attempt path call] makes a call that works on [path]. *)
let attempt path call =
  try uninterrupted call with
  | Unix.Unix_error (code, _, _) -> fail "system" (path ^ ": " ^ Unix.error_message code)

(* Nothing rests on the end of what was only read, nor of what already failed. *)
let close_quietly descriptor = try Unix.close descriptor with Unix.Unix_error _ -> ()

let rec write_from write at length =
  if at < length then
    write_from write (at + uninterrupted (fun () -> write at (length - at))) length

(* Lines *)

let class_name : R.class_ -> string = function
  | Pass -> "pass"
  | Failure -> "failure"
  | Infrastructure_error -> "infrastructure-error"
  | Timeout -> "timeout"

let line outcome ~label ~test key =
  let key = Option.fold key ~none:"by-name" ~some:Test_key.hex in
  let verb, more = match outcome with
    | Hit -> "hit", []
    | Ran (class_, _) -> class_name class_, []
    | Unavailable capability -> "unavailable", [capability] in
  String.concat " " (verb :: label :: Test_file.test_field test :: key :: more) ^ "\n"

(* Why a run is neither a hit nor a pass. *)
let reason_of = function
  | Hit | Ran (R.Pass, _) -> None
  | Ran (_, reason) -> Some (Option.value reason ~default:"no reason")
  | Unavailable capability ->
      Some (Printf.sprintf "host capability %s is stated absent" capability)

let write_to descriptor text =
  write_from (Unix.single_write_substring descriptor text) 0 (String.length text)

(* Writes what a run has on the two streams of the command. *)
let tell outcome (planned : Plan.planned) =
  let label = planned.scenario.label and test = planned.test in
  try
    Option.iter (fun reason ->
        let message = Printf.sprintf "%s %s: %s" label (Test_file.test_field test) reason in
        write_to Unix.stderr (P.render (diagnostic "test" message)))
      (reason_of outcome);
    write_to Unix.stdout (line outcome ~label ~test planned.key)
  with Unix.Unix_error (code, _, _) -> fail "system" (Unix.error_message code)

(* The output directory *)

(* Runs [create] under a mask that takes nothing from the mode 0700, and gives the command its mask
   back, also when a call fails: the two programs and the runs have that of the command. *)
let with_exact_modes create =
  let mask = Unix.umask 0o077 in
  Fun.protect ~finally:(fun () -> ignore (Unix.umask mask)) create

(* The value of a function of planning. *)
let planned_of = function Ok value -> value | Error refusal -> raise (Failed refusal)

let out_of (request : Plan.request) = request.work / "out"

(* Removes the output and the trace of the last request, and makes the output empty. *)
let clear (request : Plan.request) work =
  planned_of (Plan.remove_directory work "out");
  let directory = Test_work.directory work in
  attempt (Plan.trace request) (fun () ->
      try Test_linux.unlink_at directory "trace" ~directory:false
      with Unix.Unix_error (Unix.ENOENT, _, _) -> ());
  with_exact_modes (fun () ->
      attempt (out_of request) (fun () -> Test_linux.make_directory_at directory "out" 0o700));
  held (Test_work.still_there work)

(* Creates the directory of a run in the output, and gives its path. *)
let create_output request (planned : Plan.planned) =
  let shared path =
    attempt path (fun () ->
        try Unix.mkdir path 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
    path in
  with_exact_modes (fun () ->
      let above = List.fold_left (fun above name -> shared (above / name)) (out_of request)
          (String.split_on_char ':' planned.scenario.label) in
      let path = above / planned.test in
      attempt path (fun () -> Unix.mkdir path 0o700);
      path)

(* Copies a file that a run left, of any length. *)
let copy source target =
  let input = attempt source (fun () -> Test_linux.open_no_follow source) in
  Fun.protect ~finally:(fun () -> close_quietly input) (fun () ->
      let output =
        attempt target (fun () ->
            Unix.openfile target [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL; Unix.O_CLOEXEC]
              0o644) in
      let buffer = Bytes.create 65536 in
      let rec go () =
        match attempt source (fun () -> Unix.read input buffer 0 (Bytes.length buffer)) with
        | 0 -> ()
        | count ->
            attempt target (fun () -> write_from (Unix.single_write output buffer) 0 count);
            go () in
      (try
         go ();
         (* Whatever the umask. *)
         attempt target (fun () -> Unix.fchmod output 0o644)
       with failure -> close_quietly output; raise failure);
      (* The descriptor is gone when a signal interrupts its end. *)
      attempt target (fun () ->
          try Unix.close output with Unix.Unix_error (Unix.EINTR, _, _) -> ()))

(* A run *)

(* The names of the files of a pass. *)
let pass_names (planned : Plan.planned) =
  "stdout" :: "stderr" :: "statement" :: planned.result_files

(* The files that a run left, each with its path in the run directory. *)
let files_left run (result : R.result) =
  let stream name path = Option.to_list (Option.map (fun path -> name, path) path) in
  let statement = match result.statement with
    | Stated _ | Malformed _ -> ["statement", Test_work.run_path run / "out" / "statement"]
    | Not_read | Missing | Unreadable _ -> [] in
  let result_files = List.filter_map (fun (name, (file : R.result_file)) ->
      match file with
      | Present path -> Some (name, path)
      | Absent | Not_regular | Unreadable _ -> None) result.result_files in
  stream "stdout" result.stdout @ stream "stderr" result.stderr @ statement @ result_files

(* What the runs of a request share. *)
type session = {
  runner : Plan.runner;
  configuration : C.t;
  request : Plan.request;
  work : Test_work.t;
  store : Store.store;
  index : Test_passes.t Lazy.t;  (* forced for a run that has a key, and for no other *)
  host_paths : string list;
}

(* Gives the files of a pass as the store has them. *)
let restore session planned files =
  succeed (Test_passes.restore session.store files ~into:(create_output session.request planned))

(* Makes a run: the steps 4 to 7 of the reference, but its lines. *)
let make_run session (planned : Plan.planned) =
  let run = held (Test_work.prepare session.work) in
  held (Test_work.still_there session.work);
  let made =
    succeed (Plan.materialize ~runner:session.runner session.request session.store run planned
               ~host_paths:session.host_paths) in
  let result = R.run run made in
  let left = files_left run result in
  (match result.class_, planned.key with
   | Pass, Some key ->
       restore session planned
         (succeed (Test_passes.publish (Lazy.force session.index) session.store key left))
   | Pass, None | (Failure | Infrastructure_error | Timeout), _ ->
       let into = create_output session.request planned in
       List.iter (fun (name, path) -> copy path (into / name)) left);
  held (Test_work.remove session.work);
  Ran (result.class_, result.reason)

let answer session (planned : Plan.planned) =
  let found = match planned.key with
    | None -> Test_passes.Miss
    | Some key ->
        succeed (Test_passes.lookup (Lazy.force session.index) session.store key
                   ~names:(pass_names planned)) in
  let outcome = match found with
    | Test_passes.Hit files -> restore session planned files; Hit
    | Test_passes.Miss ->
        (* Planning refused a capability that is not stated. *)
        if List.assoc planned.capability session.configuration.capabilities then
          make_run session planned
        else begin
          ignore (create_output session.request planned);
          Unavailable planned.capability
        end in
  tell outcome planned;
  outcome

(* The host paths *)

(* The bound of their file ([system/test-runner/docs/formats.md], "Host paths"). *)
let max_host_paths = 1_048_576

(* A path that does not exist has nothing to hide. *)
let resolve path =
  attempt path (fun () ->
      try Some (Unix.realpath path)
      with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> None)

let resolve_host_paths (runner : Plan.runner) (configuration : C.t) (request : Plan.request)
    (verified : C.verified) =
  (* A path to resolve, with the words that name it. *)
  let line ?at keyword given =
    Option.value at ~default:given, Printf.sprintf "%s: %s %s" configuration.file keyword given in
  let hidden path = line "hidden path" path in
  let listed =
    [line "workspace" request.workspace;
     line "store" configuration.store;
     line "index" configuration.index;
     line "passes" configuration.passes ~at:verified.passes;
     line "scratch" configuration.scratch;
     line "work" configuration.work ~at:request.work]
    @ List.map hidden configuration.hidden_paths in
  (* The root is the one resolved path that the format does not have. *)
  let visible (path, words) =
    match resolve path with
    | Some "/" -> fail "config" (words ^ " leads to /")
    | Some resolved -> Some (resolved, words)
    | None -> None in
  let found = List.filter_map visible listed in
  let paths = List.sort_uniq String.compare (List.map fst found) in
  (* What was hidden when the configuration was checked is, by this very list, or nothing runs. *)
  succeed (C.check_hidden configuration verified ~hidden:paths);
  let is_refused (path, _) = match runner.host_paths [path] with
    | (_ : string) -> false
    | exception Invalid_argument _ -> true in
  let fits = match runner.host_paths paths with
    | bytes -> String.length bytes <= max_host_paths
    | exception Invalid_argument _ ->
        (* Of one path, which is named; or else of their length, since they are in order. *)
        Option.iter (fun (_, words) ->
            fail "config" (words ^ " leads to a path that the host paths cannot hold"))
          (List.find_opt is_refused found);
        false in
  if not fits then
    fail ~file:configuration.file "config"
      (Printf.sprintf "the host paths are longer than %d bytes" max_host_paths);
  paths

(* The two looks *)

(* What the command makes in a work directory. *)
let work_names = ["out"; "package"; "requests"; "run"; "trace"]

(* Taking the work directory removes whatever is at [run] in it, and the request what is at [out]
   and at [trace]: so nothing of the configuration may be there, and nothing that the command did
   not make. [locked] is the work directory and where it is, once its lock is held. *)
let look ?locked (configuration : C.t) ~workspace =
  let verified = succeed (C.check ?work_at:(Option.map snd locked) configuration ~workspace) in
  let work = configuration.work in
  let check_names directory =
    List.sort String.compare (attempt work (fun () -> Test_linux.names directory))
    |> List.find_opt (fun name -> not (List.mem name work_names))
    |> Option.iter (fun name ->
           fail "config"
             (Printf.sprintf "%s: work %s holds %s, which the test command did not make"
                configuration.file work name)) in
  (match locked with
   | Some (directory, _) -> check_names directory
   | None ->
       (* One that does not exist is left to the lock to refuse. *)
       Option.iter (fun path ->
           let directory = attempt work (fun () -> Test_linux.open_directory path) in
           Fun.protect ~finally:(fun () -> close_quietly directory)
             (fun () -> check_names directory))
         (resolve work));
  verified

(* The request *)

let is_good = function
  | Hit | Ran (R.Pass, _) -> true
  | Ran ((R.Failure | R.Infrastructure_error | R.Timeout), _) | Unavailable _ -> false

(* The line that ends planning. The programs write no more after it, and one of them may have left
   its last line without an end. *)
let tell_planned runs =
  try write_to Unix.stdout (Printf.sprintf "\nplanned %d\n" (List.length runs))
  with Unix.Unix_error (code, _, _) -> fail "system" (Unix.error_message code)

(* The steps 3 to 6 of the reference: whether every run is a hit or a pass. *)
let make ~runner (configuration : C.t) (request : Plan.request) labels work
    (verified : C.verified) =
  clear request work;
  let projects =
    planned_of (P.create ~limits:configuration.limits ~root:request.workspace
                  ~language_library:configuration.language_library
                  ~namespace_projects:configuration.namespace_projects) in
  let runs =
    planned_of (Plan.plan ~runner ~capabilities:configuration.capabilities ~work projects request
                  labels) in
  tell_planned runs;
  Store.with_store request.store (fun store ->
      let index = lazy (succeed (Test_passes.open_ verified.passes)) in
      (* Before the host paths, which are those of what exists. A request whose every run is of a
         scenario by name neither opens the index nor makes it. *)
      if List.exists (fun (planned : Plan.planned) -> Option.is_some planned.key) runs then
        ignore (Lazy.force index);
      let host_paths = resolve_host_paths runner configuration request verified in
      let session = {runner; configuration; request; work; store; index; host_paths} in
      (* Every run is made, also after one that did not pass. *)
      List.fold_left (fun good planned -> is_good (answer session planned) && good) true runs)

(* Whether something is at [WORK/run]. A look that fails does not say that nothing is. *)
let has_run_directory work =
  match uninterrupted (fun () -> Test_linux.mode_at (Test_work.directory work) "run") with
  | _ -> true
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> false
  | exception Unix.Unix_error _ -> true

(* Removes the run directory, when there is one, and releases the work directory. One whose run
   directory stays is not released: its lock lasts until the command ends. That is also so of a run
   directory that [Test_work.prepare] made in part and could not remove, which [Test_work.remove]
   does not know. *)
let give_back work =
  match Test_work.remove work with
  | Ok () -> if not (has_run_directory work) then Test_work.release work; []
  | Error text -> [diagnostic "work" text]

let status_of refusal =
  match refusal.P.code with "usage" | "config" -> 2 | _ -> 1

(* Nothing is left to tell a failure to: the status says that there was one. *)
let report refusals =
  try List.iter (fun refusal -> write_to Unix.stderr (P.render refusal)) refusals
  with Unix.Unix_error _ -> ()

let request_of (configuration : C.t) ~workspace ~work : Plan.request =
  {configuration = configuration.file; workspace; work;
   hlab_build = configuration.hlab_build; build_config = configuration.build_config;
   hlab_package = configuration.hlab_package; package_config = configuration.package_config;
   store = configuration.store; index = configuration.index; scratch = configuration.scratch}

(* The steps 2 to 7, from the lock on. *)
let run_locked ~runner (configuration : C.t) ~workspace labels =
  let verified = ref None in
  (* The look that the removals rest on: a link may have turned while the lock was waited for. *)
  let check directory path =
    match look configuration ~workspace ~locked:(directory, path) with
    | found -> verified := Some found; Ok ()
    | exception Failed refusal -> Error (refusal.P.code, refusal.message) in
  match Test_work.acquire ~check configuration.work with
  | Error (code, text) -> let refusal = diagnostic code text in report [refusal]; status_of refusal
  | Ok work ->
      let request = request_of configuration ~workspace ~work:(Test_work.path work) in
      let made =
        try Ok (make ~runner configuration request labels work (Option.get !verified)) with
        | Failed refusal -> Error refusal
        | Store.Error (code, message) ->
            Error (diagnostic (if code = Store.err_corrupt then "store-corrupt" else "store")
                     message)
        | Unix.Unix_error (code, _, _) -> Error (diagnostic "system" (Unix.error_message code))
        (* A handler of the command, or a defect. *)
        | failure -> ignore (give_back work); raise failure in
      let left = give_back work in
      match made, left with
      | Ok true, [] -> 0
      | Ok _, left -> report left; 1
      | Error refusal, left -> report (refusal :: left); status_of refusal

let run ~runner configuration ~workspace labels =
  match look configuration ~workspace with
  | (_ : C.verified) -> run_locked ~runner configuration ~workspace labels
  | exception Failed refusal -> report [refusal]; status_of refusal
