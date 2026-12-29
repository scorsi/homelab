module A = Test_artifact_report
module B = Sexp_budget
module E = Sexp_eval
module F = Test_file
module P = Test_projects
module V = Sexp_value

let ( / ) = Filename.concat

type declaration = {
  backend : string;
  environments : string list;
  grace_ms : int;
  limits : F.limits;
  namespace : string;
  scenario : string;
  soft_deadline_ms : int;
  test : string;
}

type runner = {
  interface : E.interface;
  handed : string list;
  backends : (string * string) list;
  declaration : declaration -> string;
  host_paths : string list -> string;
  module_path : string -> string;
}

type request = {
  configuration : string;
  workspace : string;
  revision : string;
  hlab_build : string;
  build_config : string;
  hlab_package : string;
  package_config : string;
  store : string;
  index : string;
  scratch : string;
  trace : string;
  work : string;
}

type source = Artifact of Cas_ref.blob | Bytes of string
type file = { path : string; executable : bool; source : source }
type root = { directory : string; candidate : Cas_ref.node; packages : Cas_ref.node list }

type planned = {
  scenario : F.scenario;
  test : string;
  capability : string;
  program : string;
  deadline_ms : int;
  memory_bytes : int;
  result_files : string list;
  files : file list;
  roots : root list;
  key : Test_key.t option;
}

(* Refusals *)

exception Refused of P.diagnostic

let refuse ?file code fmt =
  Printf.ksprintf (fun message ->
      raise (Refused {P.code; file; location = None; message; chain = []})) fmt

(* A refusal of the code [test], on one line, at a place. *)
let refuse_at place fmt =
  Printf.ksprintf (fun message ->
      raise (Refused {P.code = "test"; file = None; location = Some place; message; chain = []}))
    fmt

let refuse_scenario (scenario : F.scenario) fmt =
  Printf.ksprintf (refuse_at scenario.defined_at "scenario %s: %s" scenario.name) fmt

let storing call =
  try call () with
  | Store.Error (status, message) ->
      refuse (if status = Store.err_corrupt then "store-corrupt" else "store") "%s" message

(* What is printed here is small: this budget never runs out. *)
let unlimited =
  B.start ~now:(fun () -> 0.) ~time_ms:infinity ~memory_bytes:infinity ~max_depth:max_int

let quoted text = Sexp_printer.to_string unlimited (V.String text)

(* System calls *)

let rec uninterrupted call =
  try call () with Unix.Unix_error (Unix.EINTR, _, _) -> uninterrupted call

(* [attempt path call] makes a call that works on [path]. *)
let attempt path call =
  try uninterrupted call with
  | Unix.Unix_error (code, _, _) -> refuse "system" "%s: %s" path (Unix.error_message code)

(* Nothing rests on the end of what was only read. *)
let close_quietly descriptor = try Unix.close descriptor with Unix.Unix_error _ -> ()

let using descriptor use =
  Fun.protect ~finally:(fun () -> close_quietly descriptor) (fun () -> use descriptor)

let write_all descriptor text =
  let length = String.length text in
  let rec from at =
    if at < length then
      from (at + uninterrupted (fun () ->
          Unix.single_write_substring descriptor text at (length - at))) in
  from 0

(* Closes a file that was written. The descriptor is gone when a signal interrupts its end. *)
let close_written path file =
  attempt path (fun () ->
      try Unix.close file with Unix.Unix_error (Unix.EINTR, _, _) -> ())

(* Gives each piece of what a descriptor holds, to its end. *)
let read_pieces descriptor use =
  let buffer = Bytes.create 65536 in
  let rec go () =
    match uninterrupted (fun () -> Unix.read descriptor buffer 0 (Bytes.length buffer)) with
    | 0 -> ()
    | count -> use (Bytes.sub_string buffer 0 count); go () in
  go ()

(* The two programs *)

(* Starts a program by its path, without any environment. *)
let start program arguments ~output =
  let input = Unix.openfile "/dev/null" [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 in
  using input (fun input ->
      Unix.create_process_env program (Array.of_list (program :: arguments)) [||]
        input output Unix.stderr)

let cannot_run code program error =
  refuse code "cannot run %s: %s" program (Unix.error_message error)

type ending = Status of int | Signal of int

let ending_of = function
  | Unix.WEXITED status -> Status status
  | Unix.WSIGNALED signal | Unix.WSTOPPED signal -> Signal (Test_linux.signal_number signal)

let wait_once pid = ending_of (snd (uninterrupted (fun () -> Unix.waitpid [] pid)))

(* Waits for a program in every case: when an exception leaves the wait, as that of a handler of a
   signal of the caller, it is made again with every signal blocked, then the exception goes on. *)
let wait pid =
  try wait_once pid
  with cause ->
    let mask = Test_linux.block_signals () in
    (try ignore (wait_once pid) with _ -> ());
    Test_linux.restore_signals mask;
    raise cause

(* The scenarios asked *)

(* A scenario that the request asks for, with every scenario of its project. *)
type asked = { project : P.project; scenario : F.scenario; siblings : F.scenario list }

let find_scenarios index modules labels =
  let evaluated = Hashtbl.create 16 in
  let scenarios (project : P.project) =
    match Hashtbl.find_opt evaluated project.name with
    | Some scenarios -> scenarios
    | None ->
        match F.evaluate index modules project with
        | Ok scenarios -> Hashtbl.add evaluated project.name scenarios; scenarios
        | Error diagnostic -> raise (Refused diagnostic) in
  List.map (fun label ->
      let name = List.hd (String.split_on_char ':' label) in
      let project = match P.project index name with
         | Some project when project.kind = P.Workspace -> project
         | Some _ | None -> refuse "test" "unknown project %s in %s" name label in
      if project.test_file = None then refuse "test" "project %s has no test file" name;
      let siblings = scenarios project in
      match List.find_opt (fun (s : F.scenario) -> String.equal s.label label) siblings with
      | Some scenario -> {project; scenario; siblings}
      | None -> refuse "test" "unknown scenario %s" label) labels

let capability_of runner (scenario : F.scenario) =
  match List.assoc_opt scenario.backend runner.backends with
  | Some capability -> capability
  | None -> refuse_scenario scenario "unknown backend %s" (quoted scenario.backend)

let check_backend runner capabilities request {scenario; _} =
  let capability = capability_of runner scenario in
  if not (List.mem_assoc capability capabilities) then
    refuse ~file:request.configuration "config"
      "missing capability %s, which backend %s requires" capability scenario.backend

(* Scenario namespaces *)

type defined = {
  name : string;
  at : V.location;
  is_test : bool;
  is_function : bool;
  parameters : string list;  (* of a test only *)
}

(* What planning reads of a loaded namespace, once, under the budget of its load. *)
type loaded = {
  local : bool;  (* it is under tests/modules of the project *)
  export : V.location option;
  definitions : defined list;
  closure : (string * string) list;  (* each namespace with its bytes *)
}

let describe index budget (definition : E.definition) =
  let stated name =
    Option.bind definition.metadata
      (V.Map.find budget (V.Keyword {V.namespace = None; name})) in
  let is_test = match stated "test" with Some (V.Bool true) -> true | _ -> false in
  (* As the runner reads them. *)
  let parameters = match stated "arglists" with
    | Some (V.List (V.Vector (items, _) :: _, _)) when is_test ->
        List.map (Sexp_printer.to_string budget) (V.Vector.to_list budget items)
    | _ -> [] in
  let is_function = match definition.value with Some (V.Function _) -> true | _ -> false in
  {name = definition.name; at = P.absolute index definition.defined_at; is_test; is_function;
   parameters}

let load index modules runner {project; scenario; _} =
  let limits : P.limits = P.limits index in
  let namespace = scenario.namespace and place = scenario.defined_at in
  let last = P.Loading (namespace, scenario.label) in
  let file = Option.get project.test_file in
  try
    let budget =
      B.start ~now:Test_linux.monotonic_time ~time_ms:limits.time_ms
        ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
    let serving = P.of_scenario modules budget project in
    let e = E.create budget ~namespace:"test-command"
        {resolver = P.resolver serving; interfaces = [Sexp_kernel.interface; runner.interface]} in
    match E.load e namespace with
    | E.Value _ ->
        B.check budget;
        let local = match P.origin serving namespace with
          | Some origin -> origin.local
          | None -> false in
        (* A native namespace loads too, and has no definition of the language. *)
        let definitions =
          if local then List.map (describe index budget) (E.definitions e ~namespace) else [] in
        let export = if local then P.states_export serving namespace else None in
        let closure = List.map (fun (name, (found : E.found)) -> name, found.bytes)
            (P.found serving) in
        B.check budget;
        {local; export; definitions; closure}
    | outcome ->
        raise (Refused (P.failure index serving e ~loaded:namespace ~file ~unlocated:(Some place)
                          ~last outcome))
  with B.Exhausted kind ->
    let kind = match kind with
      | B.Time -> "time"
      | B.Memory -> "memory"
      | B.Depth -> "depth"
      | B.Grace -> invalid_arg "Test_plan: the host asks for no cancellation" in
    raise (Refused
             {P.code = "evaluation-" ^ kind ^ "-limit"; file = Some file; location = Some place;
              message = Printf.sprintf "evaluation exceeded its %s limit" kind; chain = [last]})

(* Everything of a scenario but the tests that no scenario holds. *)
let check_scenario runner ({project; scenario; _}, loaded) =
  let namespace = scenario.namespace in
  if not loaded.local then
    refuse_scenario scenario "%s is not under tests/modules of %s" namespace project.name;
  Option.iter (fun at ->
      refuse_at at "%s is under tests/modules and states an :export" namespace) loaded.export;
  let tests = List.map (fun test ->
      match List.find_opt (fun defined -> String.equal defined.name test) loaded.definitions with
      | Some defined -> defined
      | None -> refuse_scenario scenario "%s defines no test %s" namespace test) scenario.tests in
  List.iter (fun {at; name; is_test; _} ->
      if not is_test then refuse_at at "%s/%s is not a test" namespace name) tests;
  List.iter (fun {at; name; is_function; _} ->
      if not is_function then refuse_at at "%s/%s is not a function" namespace name) tests;
  List.iter (fun {at; name; parameters; _} ->
      List.iter (fun parameter ->
          if not (List.mem_assoc parameter scenario.environments
                  || List.mem parameter runner.handed) then
            refuse_at at
              "%s/%s: the parameter %s is neither an environment of the scenario %s nor one of %s"
              namespace name parameter scenario.name (String.concat ", " runner.handed))
        parameters) tests;
  (* The resolver finds files whose names the formats of the runner do not have. *)
  List.iter (fun (name, _) ->
      match runner.module_path name with
      | (_ : string) -> ()
      | exception Invalid_argument _ ->
          refuse_scenario scenario "%s is not a namespace name" name) loaded.closure

let check_held ({project; scenario; siblings}, loaded) =
  let namespace = scenario.namespace in
  let is_held name =
    List.exists (fun (sibling : F.scenario) ->
        String.equal sibling.namespace namespace && List.mem name sibling.tests) siblings in
  List.iter (fun {at; name; is_test; _} ->
      if is_test && not (is_held name) then
        refuse_at at "%s/%s is a test that no scenario of %s holds" namespace name project.name)
    loaded.definitions

(* Loads each namespace once for a project, and gives each scenario with what was loaded. Every
   namespace is loaded before any scenario is checked, and every scenario is checked before any
   test that none holds is looked for. *)
let load_namespaces index modules runner asked =
  let namespaces = Hashtbl.create 16 in
  let loaded = List.map (fun ({project; scenario; _} as one) ->
      let key = project.name, scenario.namespace in
      let loaded = match Hashtbl.find_opt namespaces key with
        | Some loaded -> loaded
        | None ->
            let loaded = load index modules runner one in
            Hashtbl.add namespaces key loaded;
            loaded in
      one, loaded) asked in
  List.iter (check_scenario runner) loaded;
  List.iter check_held loaded;
  loaded

(* The build engine *)

let is_directory mode = mode land 0o170000 = 0o040000
let is_regular mode = mode land 0o170000 = 0o100000

(* Removes what a directory holds: no link is followed and no mount crossed. *)
let rec empty directory path =
  List.iter (fun name ->
      let entry = path / name in
      let on call = attempt entry (fun () -> call directory name) in
      let inside = is_directory (on Test_linux.mode_at) in
      if inside then remove_inside directory name entry;
      on (Test_linux.unlink_at ~directory:inside))
    (attempt path (fun () -> Test_linux.names directory))

and remove_inside parent name path =
  let on call = attempt path (fun () -> call parent name) in
  let opened =
    match on (fun parent name ->
        try Some (Test_linux.open_directory_at parent name)
        with Unix.Unix_error (Unix.EACCES, _, _) -> None) with
    | Some opened -> opened
    | None ->
        (* Opened without a permission first, which refuses a link and a mount. *)
        using (on Test_linux.open_directory_path_at) (fun _ ->
            on (fun parent name -> Test_linux.chmod_at parent name 0o700));
        on Test_linux.open_directory_at in
  using opened (fun opened ->
      attempt path (fun () -> Unix.fchmod opened 0o700);
      empty opened path)

(* Makes the directory of the reports, empty, and gives its path. *)
let prepare_requests work =
  let name = "requests" in
  let path = work / name in
  let opened = attempt work (fun () -> Unix.openfile work [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  using opened (fun parent ->
      (match attempt path (fun () ->
           try Some (Test_linux.mode_at parent name)
           with Unix.Unix_error (Unix.ENOENT, _, _) -> None) with
       | None -> ()
       | Some mode when not (is_directory mode) ->
           refuse "system" "%s: %s" path (Unix.error_message Unix.ENOTDIR)
       | Some _ ->
           remove_inside parent name path;
           attempt path (fun () -> Test_linux.unlink_at parent name ~directory:true));
      attempt path (fun () -> Test_linux.make_directory_at parent name 0o700));
  path

let targets_of (scenario : F.scenario) =
  let target = function
    | F.File {target; _} | F.Directory {target; _} -> Some target
    | F.Root _ | F.Workspace _ | F.Toolchains _ | F.Build_config _ -> None in
  scenario.runner
  :: List.concat_map (fun (_, contents) -> List.filter_map target contents) scenario.environments

let labels_of scenarios = List.sort_uniq String.compare (List.concat_map targets_of scenarios)

let run_hlab_build request (project : P.project) ~report labels =
  let option = if project.product = "" then "--outside-consumer" else "--system-consumer" in
  let arguments =
    ["artifacts"; "--config"; request.build_config; "--workspace"; request.workspace;
     "--store"; request.store; "--index"; request.index; "--scratch"; request.scratch;
     "--trace"; request.trace; option; project.name; "--emit"; report] @ labels in
  match start request.hlab_build arguments ~output:Unix.stdout with
  | pid -> wait pid
  | exception Unix.Unix_error (error, _, _) -> cannot_run "build" request.hlab_build error

let refuse_ending consumer = function
  | Status status ->
      refuse "build" "hlab-build artifacts for project %s exited with status %d" consumer status
  | Signal signal ->
      refuse "build" "hlab-build artifacts for project %s was killed by signal %d" consumer signal

(* The engine refused the labels of a project, or could not build them: finds for which of its
   scenarios. *)
let locate_refusal request requests (project : P.project) (scenarios : F.scenario list) =
  let consumer = project.name in
  let is_refused (scenario : F.scenario) =
    let report = requests / Printf.sprintf "%s.%s.report" consumer scenario.name in
    match run_hlab_build request project ~report (labels_of [scenario]) with
    | Status status -> status <> 0
    | Signal _ as ending -> refuse_ending consumer ending in
  let refused = match scenarios with
    | [scenario] -> Some scenario
    | scenarios -> List.find_opt is_refused scenarios in
  match refused with
  | Some scenario ->
      refuse_scenario scenario "hlab-build refused its labels or could not build them"
  | None -> refuse_ending consumer (Status 1)

(* The engine that wrote a report is trusted to end it: it has no bound. *)
let read_report ~consumer ~labels path =
  let refuse message =
    refuse "build" "artifact report for project %s: %s" consumer message in
  let bytes = Buffer.create 4096 in
  (try
     let file =
       uninterrupted (fun () ->
           Unix.openfile path [Unix.O_RDONLY; Unix.O_NONBLOCK; Unix.O_CLOEXEC] 0) in
     using file (fun file -> read_pieces file (Buffer.add_string bytes))
   with Unix.Unix_error (code, _, _) -> refuse (Unix.error_message code));
  match A.decode (Buffer.contents bytes) with
  | Error message -> refuse message
  | Ok report when report.consumer <> consumer -> refuse ("consumer is " ^ report.consumer)
  | Ok report ->
      let given = List.map (fun (target : A.target) -> target.label) report.targets in
      if List.equal String.equal given labels then report
      else refuse "targets differ from those asked"

(* The reports, by the name of the project. *)
let ask_engine request asked =
  let requests = prepare_requests request.work in
  let by_name (a : P.project) (b : P.project) = String.compare a.name b.name in
  let projects = List.sort_uniq by_name (List.map (fun {project; _} -> project) asked) in
  List.map (fun (project : P.project) ->
      let consumer = project.name in
      let scenarios = List.filter_map (fun {project; scenario; _} ->
          if String.equal project.name consumer then Some scenario else None) asked in
      let labels = labels_of scenarios in
      let report = requests / (consumer ^ ".report") in
      match run_hlab_build request project ~report labels with
      | Status 0 -> consumer, read_report ~consumer ~labels report
      | Status 1 -> locate_refusal request requests project scenarios
      | ending -> refuse_ending consumer ending) projects

(* What the request gives *)

(* A file of the workspace, by its path from the root. *)
type copied = { from : string; is_executable : bool; blob : Cas_ref.blob }

(* A content that takes files of the workspace: the label of its scenario, the name of its
   environment and its number there, from 1. *)
type place = string * string * int

(* What the contents of the request place: the files of each content that takes some of the
   workspace, and the build configuration, empty when no scenario asked has it. *)
type given = { copies : (place, copied list) Hashtbl.t; build_configuration : string }

let has_build_config (scenario : F.scenario) =
  List.exists (fun (_, contents) ->
      List.exists (function
          | F.Build_config _ -> true
          | F.File _ | F.Directory _ | F.Root _ | F.Workspace _ | F.Toolchains _ -> false)
        contents) scenario.environments

(* A path in a directory of an environment, [.] being the environment. *)
let within directory path = if directory = "." then path else directory / path

(* A path of the format of the runner. *)
let is_environment_path path = F.is_file_path path && String.is_valid_utf_8 path

(* The most links followed one by one, as the system does for a path. *)
let max_links = 40

(* Where a path leads, its symbolic links followed as far as it exists, as the build engine resolves
   the paths that it is given. A link that leads to nothing yet is followed too: what is written
   there appears where it leads. *)
let resolved path =
  let rec follow links path =
    match uninterrupted (fun () -> Unix.realpath path) with
    | path -> path
    | exception Unix.Unix_error _ ->
        match uninterrupted (fun () -> Unix.readlink path) with
        | target when links < max_links ->
            follow (links + 1)
              (if Filename.is_relative target then Filename.dirname path / target else target)
        | _ | exception Unix.Unix_error _ ->
            let above = Filename.dirname path in
            if above = path then path
            else
              let above = follow links above in
              match Filename.basename path with
              | "." -> above
              | ".." -> Filename.dirname above
              | name -> above / name in
  follow 0 path

(* A copy must not take what the request itself writes. [root] is where the workspace leads. *)
let check_outside_workspace request root scenario =
  let prefix = if root = "/" then root else root ^ "/" in
  (* The file of the trace may be a link: the directory of what it leads to counts as well as the
     one that it is named in. *)
  let trace = resolved request.trace in
  let trace_directory = if trace = root then root else Filename.dirname trace in
  List.iter (fun (name, directory) ->
      if directory = root || String.starts_with ~prefix directory then
        refuse_scenario scenario "the workspace holds --%s %s, which a copy would take"
          name directory)
    ["store", resolved request.store; "index", resolved request.index;
     "scratch", resolved request.scratch; "trace", resolved (Filename.dirname request.trace);
     "trace", trace_directory]

(* The workspace is read component by component, from its open root. Paths are from the root. *)

(* An entry as it was looked at in the directory that holds it, itself when it is a link. *)
type seen = { name : string; mode : int; identity : int * int }

(* Entries that were looked at, and those inside each directory. *)
type tree = File of seen | Directory of seen * tree list

let below inside name = if inside = "" then name else inside / name

let look root parent path =
  let name = Filename.basename path in
  attempt (root / path) (fun () ->
      match Test_linux.look_at parent name with
      | mode, device, number -> Some {name; mode; identity = device, number}
      | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None)

(* An entry that its directory listed. *)
let look_listed root parent path =
  match look root parent path with
  | Some seen -> seen
  | None -> refuse "system" "%s: %s" (root / path) (Unix.error_message Unix.ENOENT)

(* Opens a directory or a regular file that was looked at, and gives it to [use] with its status. An
   entry that was replaced since is a failure: nothing of it is read. *)
let open_seen root parent path seen use =
  let at = root / path in
  let is_directory = is_directory seen.mode in
  using (attempt at (fun () -> Test_linux.open_entry_at parent seen.name ~directory:is_directory))
    (fun opened ->
       let found = attempt at (fun () -> Unix.fstat opened) in
       let kind = if is_directory then Unix.S_DIR else Unix.S_REG in
       if found.st_kind <> kind || (found.st_dev, found.st_ino) <> seen.identity then
         refuse "system" "%s: changed while the workspace was read" at;
       use opened found)

(* Opens the root of the workspace for every content that takes files of it, once [check] has refused
   what it must of the path where the workspace leads. That path is resolved once, and what is
   opened there is the directory that was there before the check. *)
let open_root request ~check =
  let path = resolved request.workspace in
  let checked =
    match uninterrupted (fun () -> Unix.lstat path) with
    | found -> Some (found.st_dev, found.st_ino)
    | exception Unix.Unix_error _ -> None in
  check path;
  let opened = attempt request.workspace (fun () -> Test_linux.open_directory path) in
  try
    if Some (attempt request.workspace (fun () -> Test_linux.identity opened)) <> checked then
      refuse "system" "%s: changed while the workspace was read" request.workspace;
    opened
  with failure -> close_quietly opened; raise failure

let names_in root opened path =
  List.sort String.compare
    (attempt (if path = "" then root else root / path) (fun () -> Test_linux.names opened))

(* What a copy names, as it is written, then as it is found. *)
type 'a names = { projects : 'a list; entries : 'a list; fixtures : 'a list }

type wanted = Copy of string names | Toolchains

(* A content that takes files of the workspace, and its number in its environment. *)
type taker = {
  by : asked;
  environment : string;
  number : int;
  directory : string;
  wanted : wanted;
}

let takers_of asked =
  List.concat_map (fun by ->
      List.concat_map (fun (environment, contents) ->
          List.filter_map Fun.id
            (List.mapi (fun i content ->
                 let taker directory wanted =
                   Some {by; environment; number = i + 1; directory; wanted} in
                 match content with
                 | F.Workspace {directory; projects; entries; fixtures} ->
                     taker directory (Copy {projects; entries; fixtures})
                 | F.Toolchains {directory} -> taker directory Toolchains
                 | F.File _ | F.Directory _ | F.Root _ | F.Build_config _ -> None) contents))
        by.scenario.environments) asked

let refuse_taker {by; environment; number; _} fmt =
  Printf.ksprintf
    (refuse_scenario by.scenario "environment %s: content %d: %s" (quoted environment) number) fmt

(* Something that a copy names, by its path, and the directories that lead to it, the first one in
   the root. *)
type named = { reached : string; leading : seen list; last : seen }

(* Looks a name up, from the root down. [missing] refuses a component that is not there. *)
let find_named root top taker ~missing path =
  let rec go parent inside leading = function
    | [] -> invalid_arg "Test_plan: an empty path"
    | name :: rest ->
        let path = below inside name in
        let seen = match look root parent path with
          | Some seen -> seen
          | None -> missing path in
        if rest = [] then
          if is_directory seen.mode || is_regular seen.mode then
            {reached = path; leading = List.rev leading; last = seen}
          else
            refuse_taker taker "the workspace holds %s, which is neither a file nor a directory"
              path
        else if not (is_directory seen.mode) then refuse_taker taker "%s is not a directory" path
        else
          open_seen root parent path seen (fun opened _ -> go opened path (seen :: leading) rest) in
  go top "" [] (String.split_on_char '/' path)

let find_project index root top taker name =
  match List.find_opt (fun (project : P.project) ->
      project.kind = P.Workspace && String.equal project.name name) (P.projects index) with
  | None -> refuse_taker taker "the workspace has no project %s" (quoted name)
  | Some project ->
      let named =
        find_named root top taker project.where
          ~missing:(refuse_taker taker "the workspace has no directory %s") in
      if not (is_directory named.last.mode) then
        refuse_taker taker "%s is not a directory" named.reached;
      named

let find_entry root top taker name =
  find_named root top taker name ~missing:(fun _ ->
      refuse_taker taker "the root of the workspace has no entry %s" (quoted name))

let find_fixture root top taker name =
  let where = taker.by.project.where in
  let fixtures = where / "fixtures" in
  let wanted = fixtures / name in
  find_named root top taker wanted ~missing:(fun path ->
      if path = wanted then refuse_taker taker "%s has no entry %s" fixtures (quoted name)
      else if path = fixtures then refuse_taker taker "%s has no fixtures directory" where
      else refuse_taker taker "the workspace has no directory %s" path)

(* TEMPORARY: the toolchain declaration and the pins are at the two paths that the catalog format of
   the build engine fixes (system/build-engine/docs/formats.md, "Toolchain catalog"):
   [toolchains.sexp] and [bootstrap/pins/PIN/MANIFEST.sha256]. This is the one place of the test
   product that holds them. The convention, with the content [:request :toolchains], leaves with
   [toolchains.sexp] when toolchains are packages. *)
let catalog = "toolchains.sexp"
let pins = "bootstrap/pins"
let is_manifest name = String.ends_with ~suffix:".sha256" name && name <> ".sha256"

(* The catalog and the pins. Nothing else of the directories that lead to them is looked at. *)
let find_toolchains root top taker =
  let regular path seen =
    if not (is_regular seen.mode) then
      refuse_taker taker "the workspace holds %s, which is not a regular file" path;
    File seen in
  let catalog = match look root top catalog with
    | Some seen -> regular catalog seen
    | None -> refuse_taker taker "the workspace has no %s" catalog in
  let manifests opened pin =
    List.filter_map (fun name ->
        if not (is_manifest name) then None
        else
          let path = below pin name in
          Some (regular path (look_listed root opened path))) (names_in root opened pin) in
  let pin opened name =
    let path = below pins name in
    match look root opened path with
    | Some seen when is_directory seen.mode ->
        Some (Directory (seen, open_seen root opened path seen (fun opened _ ->
            manifests opened path)))
    | Some _ | None -> None in
  let rec enter parent inside = function
    | [] -> List.filter_map (pin parent) (names_in root parent inside)
    | name :: rest ->
        let path = below inside name in
        match look root parent path with
        | None -> refuse_taker taker "the workspace has no directory %s" pins
        | Some seen when not (is_directory seen.mode) ->
            refuse_taker taker "%s is not a directory" path
        | Some seen ->
            [Directory (seen, open_seen root parent path seen (fun opened _ ->
                 enter opened path rest))] in
  catalog :: enter top "" (String.split_on_char '/' pins)

let refuse_named_twice taker {projects; entries; fixtures} =
  let refuse_inside holders named =
    List.iter (fun holder ->
        if String.starts_with ~prefix:(holder.reached ^ "/") named.reached then
          refuse_taker taker "%s lies in %s, which the content names too"
            (quoted named.last.name) (quoted holder.last.name)) holders in
  List.iter (refuse_inside entries) projects;
  List.iter (refuse_inside (projects @ entries)) fixtures

(* What is named, in the directories that lead to it, and the path of each entry inside that a copy
   cannot have. What Git keeps, an entry named [.git], is not looked at. *)
let list_named root top {leading; last; _} =
  let others = ref [] in
  let rec inside opened path =
    List.concat_map (fun name ->
        if name = ".git" then []
        else
          let path = below path name in
          let seen = look_listed root opened path in
          if is_directory seen.mode then [listed opened path seen]
          else if is_regular seen.mode then [File seen]
          else (others := path :: !others; [])) (names_in root opened path)
  and listed parent path seen =
    Directory (seen, open_seen root parent path seen (fun opened _ -> inside opened path)) in
  let rec reach parent at = function
    | [] ->
        if is_directory last.mode then listed parent (below at last.name) last else File last
    | seen :: rest ->
        let path = below at seen.name in
        Directory (seen, [open_seen root parent path seen (fun opened _ -> reach opened path rest)])
  in
  let tree = reach top "" leading in
  tree, !others

let files_of trees =
  let rec go inside = function
    | File seen -> [below inside seen.name]
    | Directory (seen, trees) -> List.concat_map (go (below inside seen.name)) trees in
  List.sort String.compare (List.concat_map (go "") trees)

(* Copies an open file, at [source], to a file of the command, which replaces what it held. *)
let copy_file input source target =
  let output =
    attempt target (fun () ->
        Unix.openfile target [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC; Unix.O_CLOEXEC] 0o600) in
  (try
     attempt source (fun () ->
         read_pieces input (fun piece -> attempt target (fun () -> write_all output piece)))
   with failure -> close_quietly output; raise failure);
  close_written target output

(* Puts each file of the trees in the store, once, and gives them by their paths. The store reads a
   file of the command, in [WORK/requests], and not the one of the workspace: its message would not
   name what it could not read, nor tell it from a failure of its own. *)
let store_files request top trees =
  let root = request.workspace in
  let stored = Hashtbl.create 1024 in
  let staged = prepare_requests request.work / "workspace-file" in
  let remove () =
    attempt staged (fun () ->
        try Unix.unlink staged with Unix.Unix_error (Unix.ENOENT, _, _) -> ()) in
  (try
     storing (fun () ->
         Store.with_store request.store (fun store ->
             let rec put parent inside = function
               | File seen ->
                   let path = below inside seen.name in
                   if not (Hashtbl.mem stored path) then
                     open_seen root parent path seen (fun opened (found : Unix.stats) ->
                         copy_file opened (root / path) staged;
                         Hashtbl.add stored path
                           {from = path; is_executable = found.st_perm land 0o100 <> 0;
                            blob = Store.put_file store staged})
               | Directory (seen, trees) ->
                   let path = below inside seen.name in
                   open_seen root parent path seen (fun opened _ ->
                       List.iter (put opened path) trees) in
             List.iter (put top "") trees))
   with failure ->
     (* What went wrong first is told. *)
     (try remove () with _ -> ());
     raise failure);
  remove ();
  stored

(* Each value once, the same value and not an equal one, in the order of the first. *)
let distinct values =
  List.rev (List.fold_left (fun kept value ->
      if List.memq value kept then kept else value :: kept) [] values)

(* What a content takes, once it is found: names to be listed, or whole trees. *)
type found = Named of named names | Whole of tree list

(* Reads what the contents of the scenarios take of the workspace into the store, once, and gives
   the files of each content. Every refusal of a kind is looked for over every content before the
   next one. *)
let read_workspace index request asked =
  let copies = Hashtbl.create 64 in
  (match takers_of asked with
   | [] -> ()
   | first :: _ as takers ->
       let root = request.workspace in
       let check path = check_outside_workspace request path first.by.scenario in
       let top = open_root request ~check in
       using top (fun top ->
           (* Found once: what the first content of the kind meets is what each of them has. *)
           let toolchains = ref None in
           let find taker = match taker.wanted, !toolchains with
             | Copy {projects; entries; fixtures}, _ ->
                 let projects = List.map (find_project index root top taker) projects in
                 let entries = List.map (find_entry root top taker) entries in
                 let fixtures = List.map (find_fixture root top taker) fixtures in
                 Named {projects; entries; fixtures}
             | Toolchains, Some trees -> Whole trees
             | Toolchains, None ->
                 let trees = find_toolchains root top taker in
                 toolchains := Some trees;
                 Whole trees in
           let found = List.map (fun taker -> taker, find taker) takers in
           List.iter (function
               | taker, Named names -> refuse_named_twice taker names
               | _, Whole _ -> ()) found;
           let listings = Hashtbl.create 64 in
           let listing named =
             match Hashtbl.find_opt listings named.reached with
             | Some listing -> listing
             | None ->
                 let listing = list_named root top named in
                 Hashtbl.add listings named.reached listing;
                 listing in
           let listed = List.map (function
               | taker, Whole trees -> taker, trees
               | taker, Named {projects; entries; fixtures} ->
                   let trees, others =
                     List.split (List.map listing (projects @ entries @ fixtures)) in
                   (match List.sort String.compare (List.concat others) with
                    | [] -> ()
                    | path :: _ ->
                        refuse_taker taker
                          "the workspace holds %s, which is neither a file nor a directory" path);
                   taker, trees) found in
           let taken = List.map (fun (taker, trees) ->
               let files = files_of trees in
               List.iter (fun path ->
                   if not (is_environment_path (within taker.directory path)) then
                     refuse_taker taker "the workspace holds %s, which is no path of an environment"
                       path) files;
               taker, files) listed in
           let stored = store_files request top (distinct (List.concat_map snd listed)) in
           List.iter (fun (taker, files) ->
               Hashtbl.add copies (taker.by.scenario.label, taker.environment, taker.number)
                 (List.map (Hashtbl.find stored) files)) taken));
  copies

let read_build_config request =
  let path = request.build_config in
  let bytes = Buffer.create 4096 in
  let file = attempt path (fun () -> Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  using file (fun file ->
      attempt path (fun () -> read_pieces file (Buffer.add_string bytes)));
  Buffer.contents bytes

let read_request index request asked =
  let scenarios = List.map (fun {scenario; _} -> scenario) asked in
  let copies = read_workspace index request asked in
  let build_configuration =
    if List.exists has_build_config scenarios then read_build_config request else "" in
  {copies; build_configuration}

(* What the reports give to a scenario *)

type held =
  | Placed of { executable : bool; reference : Cas_ref.blob }
  | Given of string  (* a file that the request gives, by its bytes *)
  | Installed of { platform : string; packages : string list }

(* Something at a path of an environment. *)
type item = { at : string; held : held }

let artifacts_of report label =
  match A.find report label with
  | Some target -> target.artifacts
  | None -> invalid_arg ("Test_plan: no report for " ^ label)

(* The runner is started: an artifact of its kind that is not executable cannot be it. *)
let program_of report (scenario : F.scenario) =
  let is_program (artifact : A.artifact) = artifact.kind = A.Executable && artifact.executable in
  match List.filter is_program (artifacts_of report scenario.runner) with
  | [program] -> "runner" / program.name
  | programs ->
      refuse_scenario scenario "runner %s exports %d artifacts of the kind executable, not one"
        scenario.runner (List.length programs)

let placed (artifact : A.artifact) =
  Placed {executable = artifact.executable; reference = artifact.reference}

let place report given (scenario : F.scenario) environment number = function
  | F.Build_config {path} ->
      [{at = path; held = Given given.build_configuration}]
  | F.Workspace {directory; _} ->
      List.map (fun {from; is_executable; blob} ->
          {at = within directory from;
           held = Placed {executable = is_executable; reference = blob}})
        (Hashtbl.find given.copies (scenario.label, environment, number))
  | F.Toolchains {directory} ->
      List.map (fun {from; blob; _} ->
          {at = within directory from; held = Placed {executable = false; reference = blob}})
        (Hashtbl.find given.copies (scenario.label, environment, number))
  | F.File {path; target; artifact = name} ->
      let is_it (artifact : A.artifact) = String.equal artifact.name name in
      (match List.find_opt is_it (artifacts_of report target) with
       | Some artifact -> [{at = path; held = placed artifact}]
       | None ->
           refuse_scenario scenario
             "environment %s: content %d: target %s exports no artifact %s"
             (quoted environment) number target (quoted name))
  | F.Directory {directory; target} ->
      List.map (fun (artifact : A.artifact) ->
          {at = within directory artifact.name; held = placed artifact}) (artifacts_of report target)
  | F.Root {directory; packages; platform} ->
      [{at = directory; held = Installed {platform; packages}}]

(* Each path above a path, itself excluded. *)
let directories path =
  List.filter_map (fun at -> if path.[at] = '/' then Some (String.sub path 0 at) else None)
    (List.init (String.length path) Fun.id)

let check_places scenario environment items =
  let count paths =
    let counts = Hashtbl.create 64 in
    List.iter (fun path ->
        Hashtbl.replace counts path
          (1 + Option.value (Hashtbl.find_opt counts path) ~default:0)) paths;
    fun path -> Option.value (Hashtbl.find_opt counts path) ~default:0 in
  let files, roots = List.partition_map (fun {at; held} ->
      match held with Placed _ | Given _ -> Left at | Installed _ -> Right at) items in
  let paths = List.sort_uniq String.compare (files @ roots) in
  let files_at = count files and roots_at = count roots in
  let needed_at = count (List.concat_map directories paths) in
  (* A root holds every path under its directory. *)
  let in_root path =
    List.exists (fun root -> String.starts_with ~prefix:(root ^ "/") path) roots in
  List.iter (fun path ->
      if files_at path > 1 || roots_at path > 1 || in_root path then
        refuse_scenario scenario "environment %s: %s is placed twice"
          (quoted environment) (quoted path);
      if files_at path > 0 && (roots_at path > 0 || needed_at path > 0) then
        refuse_scenario scenario "environment %s: %s is both a file and a directory"
          (quoted environment) (quoted path)) paths

(* A scenario with the program of its runner and what each of its environments holds. *)
type resolved = {
  one : asked;
  loaded : loaded;
  artifacts : A.artifact list;  (* of the target of the runner *)
  program : string;
  environments : (string * item list) list;
}

let resolve reports given (one, loaded) =
  let scenario = one.scenario in
  let report = List.assoc one.project.name reports in
  let program = program_of report scenario in
  let environments = List.map (fun (name, contents) ->
      name, List.concat (List.mapi (fun i content ->
          place report given scenario name (i + 1) content) contents)) scenario.environments in
  List.iter (fun (name, items) -> check_places scenario name items) environments;
  {one; loaded; artifacts = artifacts_of report scenario.runner; program; environments}

(* The package manager *)

(* Runs a command of [hlab-package] and gives each of its lines, whole and with its line feed, to
   [use]; what follows the last line feed is given too, when there is something. *)
let run_hlab_package request command arguments use =
  let program = request.hlab_package in
  let read, write =
    try Unix.pipe ~cloexec:true ()
    with Unix.Unix_error (error, _, _) -> cannot_run "package" program error in
  let line = Buffer.create 256 in
  let piece text =
    let rec go = function
      | [] -> ()
      | [rest] -> Buffer.add_string line rest
      | first :: rest ->
          Buffer.add_string line first;
          Buffer.add_char line '\n';
          let whole = Buffer.contents line in
          Buffer.clear line;
          use whole;
          go rest in
    go (String.split_on_char '\n' text) in
  let read_lines () =
    try
      read_pieces read piece;
      if Buffer.length line > 0 then use (Buffer.contents line)
    with Unix.Unix_error (error, _, _) ->
      refuse "package" "hlab-package %s: %s" command (Unix.error_message error) in
  let pid =
    try using write (fun output -> start program (command :: arguments) ~output)
    with cause ->
      close_quietly read;
      (match cause with
       | Unix.Unix_error (error, _, _) -> cannot_run "package" program error
       | _ -> raise cause) in
  let ending =
    try read_lines (); close_quietly read; wait pid
    with cause ->
      (* What went wrong first is told. A program that still writes is told so, and ends: it is
         waited for whatever the exception is. *)
      (try close_quietly read with _ -> ());
      (try ignore (wait pid) with _ -> ());
      raise cause in
  match ending with
  | Status 0 -> ()
  | Status status -> refuse "package" "hlab-package %s exited with status %d" command status
  | Signal signal -> refuse "package" "hlab-package %s was killed by signal %d" command signal

type output = Package of Cas_ref.node | Candidate of Cas_ref.node | Unexpected

let read_output line =
  (* The key of a run takes no size above the largest number of the product. *)
  let has_size reference =
    Option.is_some (Int64.unsigned_to_int (String.get_int64_le (Cas_ref.any_wire reference) 1)) in
  let node text = match Cas_ref.any_of_text text with
    | Some (Cas_ref.Node node as reference) when has_size reference -> Some node
    | Some (Cas_ref.Blob _ | Cas_ref.Tree _ | Cas_ref.Node _) | None -> None in
  let is_whole = String.ends_with ~suffix:"\n" line in
  let words =
    String.split_on_char ' '
      (if is_whole then String.sub line 0 (String.length line - 1) else line) in
  match words with
  | ("package" | "candidate") :: _ :: _ when not is_whole -> Some Unexpected
  | ["package"; label; reference] when F.is_label label ->
      Some (Option.fold (node reference) ~none:Unexpected ~some:(fun node -> Package node))
  | ["candidate"; reference] ->
      Some (Option.fold (node reference) ~none:Unexpected ~some:(fun node -> Candidate node))
  | ("package" | "candidate") :: _ :: _ -> Some Unexpected
  | _ -> None

(* The candidate of a set of packages for a platform, and its package nodes. *)
let prepare_candidate request (platform, labels) =
  let arguments =
    ["--config"; request.package_config; "--workspace"; request.workspace;
     "--revision"; request.revision; "--platform"; platform;
     "--hlab-build"; request.hlab_build; "--build-config"; request.build_config;
     "--store"; request.store; "--index"; request.index; "--scratch"; request.scratch;
     "--trace"; request.trace; "--work"; request.work / "package"] @ labels in
  let kept = ref [] in
  run_hlab_package request "candidate" arguments (fun line ->
      (try write_all Unix.stdout line with
       | Unix.Unix_error (error, _, _) -> refuse "system" "%s" (Unix.error_message error));
      Option.iter (fun output -> kept := output :: !kept) (read_output line));
  let kept = List.rev !kept in
  let packages = List.filter_map (function Package node -> Some node | _ -> None) kept in
  let candidates = List.filter_map (function Candidate node -> Some node | _ -> None) kept in
  match candidates with
  | [candidate] when packages <> [] && not (List.mem Unexpected kept) -> candidate, packages
  | _ -> refuse "package" "hlab-package candidate: unexpected output"

let ask_package_manager request resolved =
  let pairs = List.concat_map (fun {environments; _} ->
      List.concat_map (fun (_, items) ->
          List.filter_map (function
              | {held = Installed {platform; packages}; _} -> Some (platform, packages)
              | {held = Placed _ | Given _; _} -> None) items) environments) resolved in
  let compare_pairs (a, a_labels) (b, b_labels) =
    match String.compare a b with
    | 0 -> List.compare String.compare a_labels b_labels
    | order -> order in
  let pairs = List.sort_uniq compare_pairs pairs in
  if pairs <> [] then begin
    let path = request.work / "package" in
    let is_there = attempt path (fun () ->
        try Unix.mkdir path 0o700; false with Unix.Unix_error (Unix.EEXIST, _, _) -> true) in
    if is_there && (attempt path (fun () -> Unix.stat path)).st_kind <> Unix.S_DIR then
      refuse "system" "%s: %s" path (Unix.error_message Unix.ENOTDIR)
  end;
  List.map (fun pair -> pair, prepare_candidate request pair) pairs

(* The runs *)

let by_path a b = String.compare a.path b.path

let plan_scenario runner candidates {one = {scenario; _}; loaded; artifacts; program; environments} =
  let stored path executable reference = {path; executable; source = Artifact reference} in
  let bytes path bytes = {path; executable = false; source = Bytes bytes} in
  let place name {at; held} =
    let directory = "environments" / name in
    let path = if at = "." then directory else directory / at in
    match held with
    | Placed {executable; reference} -> Either.Left (Either.Left (stored path executable reference))
    | Given text -> Either.Left (Either.Right (bytes path text))
    | Installed {platform; packages} ->
        let candidate, packages = List.assoc (platform, packages) candidates in
        Either.Right {directory = path; candidate; packages} in
  let contents, roots =
    List.partition_map Fun.id
      (List.concat_map (fun (name, items) -> List.map (place name) items) environments) in
  let contents, given = List.partition_map Fun.id contents in
  let shared =
    List.map (fun (held : A.artifact) ->
        stored ("runner" / held.name) held.executable held.reference) artifacts
    @ List.map (fun (name, source) -> bytes (runner.module_path name) source) loaded.closure
    @ contents in
  let reference_of file = match file.source with
    | Artifact reference -> reference
    | Bytes bytes -> storing (fun () -> Store.hash_bytes bytes) in
  let input file =
    Test_key.File
      {path = file.path; executable = file.executable; reference = reference_of file} in
  let shared_inputs () =
    List.map input shared
    @ List.map (fun {directory; packages; _} -> Test_key.Root {path = directory; packages})
      roots
    @ List.map (fun (file : file) ->
          Test_key.Given {path = file.path; reference = reference_of file}) given in
  let names = List.map fst environments in
  let result_files =
    "report"
    :: List.sort String.compare
      (List.concat_map (fun name ->
           ["environment-" ^ name ^ ".stderr"; "environment-" ^ name ^ ".stdout"]) names) in
  let deadline_ms = scenario.soft_deadline_ms + scenario.grace_ms in
  let memory_bytes = scenario.runner_memory_bytes in
  (* The key of a run, from its declaration. Nothing is hashed for a scenario asked by its name. *)
  let key = match scenario.asked with
    | F.By_name -> fun _ -> None
    | F.With_workspace ->
        let shared_inputs = shared_inputs () in
        fun declaration ->
          Some (Test_key.key (Test_key.encode
            {program; arguments = []; environment = []; deadline_ms; memory_bytes;
             states_class = true; result_files; inputs = input declaration :: shared_inputs})) in
  List.map (fun test ->
      let declaration =
        bytes "declaration.sexp"
          (runner.declaration
             {backend = scenario.backend; environments = names; grace_ms = scenario.grace_ms;
              limits = scenario.limits; namespace = scenario.namespace; scenario = scenario.label;
              soft_deadline_ms = scenario.soft_deadline_ms; test}) in
      {scenario; test; capability = capability_of runner scenario; program; deadline_ms;
       memory_bytes; result_files;
       files = List.sort by_path (declaration :: given @ shared); roots;
       key = key declaration}) scenario.tests

let plan ~runner ~capabilities index request labels =
  List.iter (fun label ->
      if not (F.is_label label) then invalid_arg ("Test_plan.plan: not a label: " ^ label)) labels;
  try
    let modules = P.modules index in
    let asked = find_scenarios index modules (List.sort_uniq String.compare labels) in
    List.iter (check_backend runner capabilities request) asked;
    let loaded = load_namespaces index modules runner asked in
    let given = read_request index request asked in
    let reports = ask_engine request asked in
    let resolved = List.map (resolve reports given) loaded in
    let candidates = ask_package_manager request resolved in
    Ok (List.concat_map (plan_scenario runner candidates) resolved)
  with Refused diagnostic -> Error diagnostic

(* Materialization *)

(* Creates the directories that lead to a path of the inputs. [made] has those that exist. *)
let rec lead_to made inputs path =
  let directory = Filename.dirname path in
  if directory <> "." && not (Hashtbl.mem made directory) then begin
    lead_to made inputs directory;
    let path = inputs / directory in
    attempt path (fun () -> Unix.mkdir path 0o700);
    Hashtbl.add made directory ()
  end

let write_file path bytes =
  let file =
    attempt path (fun () ->
        Unix.openfile path [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL; Unix.O_CLOEXEC] 0o644) in
  (try
     attempt path (fun () -> write_all file bytes);
     (* Whatever the umask. *)
     attempt path (fun () -> Unix.fchmod file 0o644)
   with failure -> close_quietly file; raise failure);
  close_written path file

(* The files of an installed root, [directory] being its path under the inputs. *)
let walk inputs directory =
  let root = inputs / directory in
  (* Each entry is reached from its open directory: its whole path may be longer than the system
     takes, and [Test_run.make] is what refuses it then. *)
  let rec go found inside opened =
    let path = if inside = "" then root else root / inside in
    let names = attempt path (fun () -> Test_linux.names opened) in
    List.fold_left (fun found name ->
        let inside = if inside = "" then name else inside / name in
        let entry = root / inside in
        let mode = attempt entry (fun () -> Test_linux.mode_at opened name) in
        if is_directory mode then
          using (attempt entry (fun () -> Test_linux.open_directory_at opened name))
            (go found inside)
        else if is_regular mode then
          {Test_run.path = directory / inside; executable = mode land 0o100 <> 0} :: found
        else refuse "package" "%s holds %s, which is neither a file nor a directory" root inside)
      found (List.sort String.compare names) in
  List.rev (using (attempt root (fun () -> Test_linux.open_directory root)) (go [] ""))

let install request made inputs {directory; candidate; _} =
  lead_to made inputs directory;
  run_hlab_package request "install"
    ["--store"; request.store; "--candidate"; Cas_ref.any_text (Cas_ref.Node candidate);
     "--root"; inputs / directory] ignore;
  walk inputs directory

let materialize ~runner request store run planned ~host_paths =
  let inputs = Test_work.inputs run in
  let made = Hashtbl.create 64 in
  let write {path; executable; source} =
    lead_to made inputs path;
    (match source with
     | Artifact reference ->
         storing (fun () -> Store.materialize store reference (inputs / path) executable)
     | Bytes bytes -> write_file (inputs / path) bytes);
    {Test_run.path; executable} in
  try
    let hidden =
      {path = "host-paths"; executable = false; source = Bytes (runner.host_paths host_paths)} in
    let files = List.map write (List.sort by_path (hidden :: planned.files)) in
    let installed = List.concat_map (install request made inputs) planned.roots in
    match Test_run.make
        {program = planned.program; arguments = []; inputs = files @ installed; environment = [];
         deadline_ms = planned.deadline_ms; memory_bytes = planned.memory_bytes;
         states_class = true; result_files = planned.result_files} with
    | Ok run -> Ok run
    | Error refusal ->
        refuse "test" "%s %s: %s" planned.scenario.label (F.test_field planned.test) refusal
  with Refused {code; message; _} -> Error (code, message)
