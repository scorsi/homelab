(* What the documented calls of an operation work on: the path of each, and which pipe is which
   (test-backend-process/docs/process.md, "Failed calls" and "What a tracer sees"). The table of
   sites has the names and the order; this has the rest. *)

open Isolation_run

(* The name of an entry of an open directory. *)
let entry base path =
  if path = "" || path = "." then base else if Filename.is_relative path then base / path else path

(* The path that a diagnostic names for a call; none for a pipe, a process, or no file. *)
let path (call : Reader.call) =
  let at d n = Some (entry (descriptor (argument call d)) (text (argument call n))) in
  let plain n = Some (text (argument call n)) in
  match call.name with
  | "openat" | "openat2" | "mkdirat" | "newfstatat" | "readlinkat" | "mount_setattr" -> at 0 1
  | "symlinkat" -> at 1 2
  | "mkdir" | "chmod" | "readlink" | "chdir" | "execve" -> plain 0
  | "rename" | "mount" -> plain 1
  | "read" | "write" | "close" | "fstat" | "fchmod" | "pread64" | "getdents64" ->
      let path = descriptor (argument call 0) in
      if not (String.starts_with ~prefix:"/" path) then None
      else if identity_file path then Some ("/proc/self" / Filename.basename path)
      else Some path
  | _ -> None

let diagnostic call message =
  match path call with
  | None -> Printf.sprintf "%s: %s" call.name message
  | Some path -> Printf.sprintf "%s %s: %s" call.name path message

(* ---- the paths of each phase ---- *)

let copied_file source target =
  ["newfstatat", source; "openat", source; "fstat", source; "openat", target; "read", source;
   "write", target; "read", source; "close", target]

let listed source target = ["openat2", source; "openat2", target; "getdents64", source]

let copied_tree source target ~link =
  let sub = source / "sub" and into = target / "sub" in
  listed source target
  @ copied_file (source / "file") (target / "file")
  @ (if link then
       ["newfstatat", source / "link"; "readlinkat", source / "link"; "symlinkat", target / "link"]
     else [])
  @ ["newfstatat", sub; "mkdirat", into]
  @ listed sub into
  @ copied_file (sub / "item") (into / "item")

let descriptor_name = "/proc/self/fd/N"

let paths_of t ~phase ~role =
  let fixtures = t.directory / "fixtures" in
  let environment = t.environment and work = t.run / "work" in
  let hidden path =
    ["openat", path; "fstat", path; "readlink", descriptor_name; "mount", path;
     "mount_setattr", path] in
  match phase, role with
  | "open", _ ->
      let seen path = ["openat", path; "readlink", descriptor_name] in
      ["openat", fixtures / "absent"]
      @ seen (fixtures / "hidden-directory") @ seen (fixtures / "hidden-file")
      @ ["openat", t.backend / "empty"; "close", t.backend / "empty";
         "mkdir", t.backend / "environments"; "chmod", t.backend / "environments"]
  | "start", _ ->
      let contents = work / "matrix-contents" in
      ["mkdir", environment; "openat", contents; "openat", environment]
      @ copied_tree contents environment ~link:false
      @ ["openat", environment; "newfstatat", environment / "incoming";
        "mkdirat", environment / "incoming";
         "newfstatat", environment / "incoming/staged"; "rename", environment / "incoming/staged"]
  | "read", _ ->
      let file = environment / "change" in
      ["openat", environment; "openat2", file; "fstat", file; "pread64", file]
  | "empty-read", _ ->
      let file = environment / "empty" in
      ["openat", environment; "openat2", file; "fstat", file]
  | "export", _ ->
      let tree = environment / "tree" and into = work / "exported" in
      ["openat", environment; "openat2", tree; "mkdir", into; "openat", into; "fchmod", into]
      @ copied_tree tree into ~link:true
  | "empty-input", "runner" -> []
  | _, "runner" ->
      let input = t.backend / "input" in
      ["openat", input; "write", input; "close", input]
  | _, "helper" ->
      List.concat_map (fun name ->
        let file = "/proc/self" / name in
        ["openat", file; "write", file; "close", file])
        ["setgroups"; "gid_map"; "uid_map"]
  | "first-killed", "first" -> ["mount", "/"]
  | _, "first" ->
      let input = if phase = "empty-input" then "/dev/null" else t.backend / "input" in
      let shown =
        [work; t.backend; t.backend / "environments"; environment]
        |> List.concat_map (fun path -> ["mount_setattr", t.run; "mkdir", path;
          "mount_setattr", t.run])
      in
      ["mount", "/"; "mount_setattr", "/"; "openat", input; "openat", t.backend / "empty";
       "openat", environment; "openat", fixtures / "absent"]
      @ hidden (fixtures / "hidden-directory") @ hidden (fixtures / "hidden-file") @ hidden t.run
        @ shown
      @ ["mount", environment; "mount_setattr", environment; "mount", "/proc"]
  | _, "command" -> ["chdir", environment; "chdir", "sub"; "execve", "../helper"]
  | _ -> failwith ("no paths are written for " ^ role ^ " in " ^ phase)

(* How many times one call follows itself on one path is the table's: here it is once. *)
let rec collapse = function
  | a :: (b :: _ as rest) when a = b -> collapse rest
  | a :: rest -> a :: collapse rest
  | [] -> []

let call_at t (site : Sites.site) =
  List.find (fun (call : Reader.call) -> call.index = site.index) (t.calls site.place)

(* The streams have no place in the order of the paths: [check_pipes] is for them. A [close] that
   counts nowhere may come in either order. *)
let check_paths t ~phase ~role sites =
  let closes = List.mem phase ["open"; "start"; "read"; "export"; "run"] in
  let stream = [t.run / "out/environment-sample.stdout"; t.run / "out/environment-sample.stderr"] in
  let seen =
    List.filter_map (fun (site : Sites.site) ->
      match path (call_at t site) with
      | Some path
        when not (List.mem path stream) && (site.call <> "close"
          || (closes && site.expectation <> Outside)) ->
          let path =
            if String.starts_with ~prefix:"/proc/self/fd/" path then descriptor_name else path in
          Some (site.call, path)
      | _ -> None)
      sites
  in
  let expected =
    List.filter (fun (call, _) -> call <> "close" || closes) (paths_of t ~phase ~role) in
  let shown_calls list = shown (List.map (fun (call, path) -> call ^ " " ^ path) list) in
  let rec compare_ n = function
    | [], [] -> ()
    | expected :: rest, seen :: others when expected = seen -> compare_ (n + 1) (rest, others)
    | expected, seen ->
        let head = function [] -> [] | first :: _ -> [first] in
        let expected = shown_calls (head expected) in
        fail ~expected:(Printf.sprintf "%s, call %d with a path: %s" role n expected)
          ~seen:(shown_calls (head seen)) ~evidence:(trace_of t.directory)
  in
  compare_ 1 (collapse expected, collapse seen)

(* ---- how openat2 opens ---- *)

(* The bits that the words of the document need, from linux/openat2.h and fcntl.h. *)
let crossing_no_mount = 0x01L  (* RESOLVE_NO_XDEV *)
let following_no_link = 0x04L  (* RESOLVE_NO_SYMLINKS *)
let below_the_root = 0x08L  (* RESOLVE_BENEATH *)
let resolution =
  List.fold_left Int64.logor 0L [crossing_no_mount; following_no_link; below_the_root]
let without_blocking = 0o4000L  (* O_NONBLOCK *)
let not_only_to_read = 0o1103L  (* O_WRONLY, O_RDWR, O_CREAT, O_TRUNC *)

(* `read` is "below the root of the environment, following no symbolic link in any component and
   crossing no mount", and refuses what is no regular file "without blocking". `export` is below the
   root too, "no link is followed and no mount crossed", and `start` copies by the same calls. *)
let check_openings t =
  let needed = if t.operation = "read" then without_blocking else 0L in
  List.iter (fun (call : Reader.call) ->
    let bad seen =
      fail
        ~expected:(Printf.sprintf "openat2 to read, flags with %Ld, mode 0, resolution with %Ld"
                     needed resolution)
        ~seen:(Printf.sprintf "%s, call %d" seen call.index) ~evidence:(trace_of t.directory)
    in
    match argument call 2 with
    | Open_how { flags; mode; resolve } ->
        if Int64.logand flags needed <> needed || Int64.logand flags not_only_to_read <> 0L
           || mode <> 0L || Int64.logand resolve resolution <> resolution then
          bad (Printf.sprintf "%Lu/%Lu/%Lu" flags mode resolve)
    | _ -> bad "no numbers")
    (named "openat2" (runner_calls t))

(* ---- the pipes ---- *)

type pipes = { report : string; go : string; output : string; error : string }

let closed (call : Reader.call) = call.name = "close"

(* R5 closes the write ends of the report, output and error pipes, the first closes that follow
   the clone of the helper; the go pipe is the one that is written. *)
let pipes_of t =
  let rec after_clone = function
    | [] -> []
    | (call : Reader.call) :: rest -> if call.name = "clone" then rest else after_clone rest
  in
  let calls = after_clone (runner_calls t) in
  let name (call : Reader.call) = descriptor (argument call 0) in
  let go =
    List.find_opt (fun (call : Reader.call) ->
      call.name = "write" && (match argument call 1 with Buffer ("!", 1) -> true | _ -> false))
      calls
  in
  match List.filter closed calls, go with
  | report :: output :: error :: _, Some go ->
      Some { report = name report; go = name go; output = name output; error = name error }
  | _ -> None

let stream_file t pipes pipe =
  if pipe = pipes.output then Some (t.run / "out/environment-sample.stdout")
  else if pipe = pipes.error then Some (t.run / "out/environment-sample.stderr")
  else None

let bytes_given (call : Reader.call) =
  match call.returned with
  | Some (Value count) -> Int64.to_int count
  | _ -> 0

(* Which pipe each documented call of the run works on, and that each stream goes to its file. *)
let check_pipes t sites =
  let evidence = trace_of t.directory in
  let pipes =
    match pipes_of t with
    | Some pipes -> pipes
    | None -> fail ~expected:"the four pipes of the run" ~seen:"fewer" ~evidence
  in
  let name pipe =
    if pipe = pipes.report then "report" else if pipe = pipes.go then "go"
    else if pipe = pipes.output then "output" else if pipe = pipes.error then "error" else pipe
  in
  let require what expected seen =
    if expected <> seen then
      fail ~expected:(what ^ ": " ^ shown expected) ~seen:(shown seen) ~evidence
  in
  let distinct = List.sort_uniq compare [pipes.report; pipes.go; pipes.output; pipes.error] in
  let is_pipe = String.starts_with ~prefix:"pipe:[" in
  if List.length distinct <> 4 || not (List.for_all is_pipe distinct) then
    fail ~expected:"four pipes" ~seen:(shown distinct) ~evidence;
  let of_step ?(role = "runner") step names =
    List.filter (fun (site : Sites.site) ->
      site.role = role && site.step = step && List.mem site.call names) sites
    |> List.map (call_at t)
  in
  let on calls = List.map (fun call -> name (descriptor (argument call 0))) calls in
  require "R2 fcntl" ["output"; "output"; "error"; "error"] (on (of_step "R2" ["fcntl"]));
  List.iter (fun pipe -> require "R7 read" ["report"] [pipe]) (on (of_step "R7" ["read"]));
  require "R9" ["go"; "go"] (on (of_step "R9" ["write"; "close"]));
  require "R13 close" ["report"; "go"; "output"; "error"; "anon_inode:[pidfd]";
    "anon_inode:[pidfd]"]
    (on (of_step "R13" ["close"]));
  require "H2 close" ["report"; "go"] (on (of_step ~role:"helper" "H2" ["close"]));
  require "F2 read" ["go"] (on (of_step ~role:"first" "F2" ["read"]));
  let record step role prefix =
    List.iter (fun call ->
      require (step ^ " write") ["report"] (on [call]);
      match argument call 1 with
      | Buffer (bytes, _)
        when String.starts_with ~prefix bytes && String.ends_with ~suffix:"\000" bytes -> ()
      | _ -> fail ~expected:(step ^ " writes the record \"" ^ prefix ^ "\"")
          ~seen:"another" ~evidence)
      (of_step ~role step ["write"])
  in
  record "H6" "helper" "first ";
  record "H8" "helper" "killed 9";
  record "F10" "first" "exited 0";
  (match of_step ~role:"command" "K1" ["dup3"] with
   | [] -> ()
   | calls ->
       let target call =
         match argument call 1 with Descriptor (n, _) -> string_of_int n | _ -> "none" in
       require "K1 dup3, targets" ["0"; "1"; "2"; "3"] (List.map target calls);
       require "K1 dup3, sources" ["output"; "error"; "report"] (List.tl (on calls)));
  (* R10 and R12: what a stream pipe gave is written, whole, before anything else is done. *)
  let rec follow order = function
    | [] -> ()
    | (call : Reader.call) :: rest when call.name = "read" ->
        let pipe = descriptor (argument call 0) in
        let rank =
          match name pipe with
          | "report" -> 0 | "output" -> 1 | "error" -> 2
          | other -> fail ~expected:"a read of the report or of a stream" ~seen:other ~evidence
        in
        if rank < order then
          fail ~expected:"the report, the output, then the error pipe"
            ~seen:("the " ^ name pipe ^ " pipe after another")
            ~evidence;
        let rec copied left = function
          | (next : Reader.call) :: rest when left > 0 ->
              if next.name <> "write"
                || Some (descriptor (argument next 0)) <> stream_file t pipes pipe
                 || bytes_given next <= 0 then
                fail ~expected:("the bytes of the " ^ name pipe ^ " pipe written to its stream")
                  ~seen:(next.name ^ " " ^ descriptor (argument next 0)) ~evidence;
              copied (left - bytes_given next) rest
          | rest when left = 0 -> rest
          | _ -> fail ~expected:("every byte of the " ^ name pipe ^ " pipe written")
              ~seen:"fewer or more" ~evidence
        in
        follow rank (if rank = 0 then rest else copied (bytes_given call) rest)
    | call :: rest when call.name = "pselect6" -> follow 0 rest
    | call :: _ -> fail ~expected:"a write after a read of its stream" ~seen:call.name ~evidence
  in
  follow 0 (of_step "R10" ["pselect6"; "read"; "write"]);
  let ending = of_step "R12" ["read"; "write"] in
  follow 0 ending;
  List.iter (fun pipe ->
    let reads = List.filter (fun call -> on [call] = [pipe]) (named "read" ending) in
    match List.rev reads with
    | { returned = Some (Value 0L); _ } :: _ -> ()
    | { returned = Some (Failed "EAGAIN"); _ } :: _ when pipe <> "report" -> ()
    | _ -> fail ~expected:("R12 reads the " ^ pipe ^ " pipe until it gives nothing")
        ~seen:"it stops before" ~evidence)
    ["report"; "output"; "error"]

(* ---- where a call lies ---- *)

(* What a call works on; and, for the runner from R10 on, whose rounds are not counted, the wait
   that the call is of and which pipe it reads. Before that the rank alone names a call. *)
let position t place (call : Reader.call) =
  let relative path =
    if below path t.directory then
      String.sub path (String.length t.directory) (String.length path - String.length t.directory)
    else path
  in
  let wait =
    if place <> runner then ""
    else
      List.fold_left (fun wait (earlier : Reader.call) ->
        if earlier.index >= call.index then wait
        else
          match earlier.name, argument earlier 1, earlier.returned with
          | "write", Buffer ("!", 1), _ -> " after R9"
          | "wait4", _, Some (Value pid) when pid > 0L -> " after R11"
          | _ -> wait)
        "" (runner_calls t)
  in
  let on =
    match path call with
    | Some path -> relative path
    | None ->
        let pipe = descriptor (argument call 0) in
        match if wait = "" then None else pipes_of t with
        | Some pipes when pipe = pipes.report -> "report"
        | Some pipes when pipe = pipes.go -> "go"
        | Some pipes when pipe = pipes.output -> "output"
        | Some pipes when pipe = pipes.error -> "error"
        | _ -> "-"
  in
  call.name ^ " " ^ on ^ wait
