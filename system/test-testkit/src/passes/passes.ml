(* The suite `passes` (docs/checks.md): the fault matrix of the on-disk index of passes,
   test-engine/docs/reuse.md, "The index of passes". The probe is started for one operation at a
   time on a fixture of its own; a traced start is cut to the calls of the table and each of them
   is failed, or the probe killed there; a lookup by another process then says what is left. *)

external private_bind : string -> string -> unit = "hlab_passes_private_bind"

let ( / ) = Filename.concat
let key = String.make 64 '1'

let fail ~expected ~seen ~evidence = Suite.fail ~expected ~seen ~evidence

let check ~evidence ~expected ~seen condition =
  if not condition then fail ~expected ~seen ~evidence

let check_string ~evidence what expected seen =
  check ~evidence ~expected:(Printf.sprintf "%s %S" what expected)
    ~seen:(Printf.sprintf "%S" seen) (expected = seen)

let read_file path = In_channel.with_open_bin path In_channel.input_all

let write_file path bytes =
  let descriptor = Unix.openfile path [ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ] 0o600 in
  Fun.protect ~finally:(fun () -> Unix.close descriptor) (fun () ->
    let written = Unix.write_substring descriptor bytes 0 (String.length bytes) in
    if written <> String.length bytes then failwith ("short write: " ^ path))

(* The programs that a case starts. *)

type child = { pid : int; identity : Host_process.identity }

(* Start [argv], whose first word is the path of the program, with no environment, the mask
   [mask] and its streams in DIRECTORY/LABEL.out and .err. With [mount], a source and a target,
   the program has a mount namespace of its own in which the source is bound over the target. *)
let spawn ?(mask = 0o077) ?stdin ?mount ~directory ~label argv =
  flush_all ();
  match Unix.fork () with
  | 0 ->
    (try
       ignore (Unix.umask mask);
       let input =
         match stdin with
         | Some descriptor -> descriptor
         | None -> Unix.openfile "/dev/null" [ O_RDONLY ] 0
       in
       Unix.dup2 ~cloexec:false input Unix.stdin;
       let stream suffix onto =
         let descriptor =
           Unix.openfile (directory / (label ^ suffix)) [ O_WRONLY; O_CREAT; O_TRUNC ] 0o600
         in
         Unix.dup2 ~cloexec:false descriptor onto;
         Unix.close descriptor
       in
       stream ".out" Unix.stdout;
       stream ".err" Unix.stderr;
       (match mount with
        | Some (source, target) -> private_bind source target
        | None -> ());
       Unix.execve (List.hd argv) (Array.of_list argv) [||]
     with exception_ ->
       let text = "cannot start: " ^ Printexc.to_string exception_ ^ "\n" in
       ignore (Unix.write_substring Unix.stderr text 0 (String.length text));
       Unix._exit 125)
  | pid ->
    (match Host_process.read pid with
     | Some found -> { pid; identity = found.identity }
     | None -> failwith "a process that was started is not in /proc")

let poll child =
  match Unix.waitpid [ WNOHANG ] child.pid with
  | 0, _ -> None
  | _, status -> Some status

let kill_and_collect child =
  ignore (Host_process.signal child.identity Sys.sigkill);
  ignore (Unix.waitpid [] child.pid)

let limit_ms = 15_000

let wait ~evidence child =
  let until = Host_clock.after (Host_clock.now ()) limit_ms in
  match Host_clock.look ~every_ms:2 ~until (fun () -> poll child) with
  | Some found -> found.value
  | None ->
    kill_and_collect child;
    fail ~expected:"an end within 15 s" ~seen:"a program that still ran" ~evidence

let status_text = function
  | Unix.WEXITED n -> "status " ^ string_of_int n
  | WSIGNALED n -> "signal " ^ string_of_int n
  | WSTOPPED n -> "stop by " ^ string_of_int n

type result = { status : Unix.process_status; out : string; err : string }

let finish ~directory ~label child =
  let status = wait ~evidence:(directory / (label ^ ".err")) child in
  { status;
    out = read_file (directory / (label ^ ".out"));
    err = read_file (directory / (label ^ ".err")) }

let run ?mask ?mount ~directory ~label argv =
  finish ~directory ~label (spawn ?mask ?mount ~directory ~label argv)

(* The arguments of the suite. *)

type setting = {
  tracer : string;
  probe : string;
  tool : string;
  table : Sites.table;
  outside : string list;
}

(* The store's hash of some bytes, asked of the store's test tool. *)
let digest setting ~directory bytes =
  let input = directory / "digest.in" in
  write_file input bytes;
  let descriptor = Unix.openfile input [ O_RDONLY; O_CLOEXEC ] 0 in
  let result =
    Fun.protect ~finally:(fun () -> Unix.close descriptor) (fun () ->
      finish ~directory ~label:"digest"
        (spawn ~stdin:descriptor ~directory ~label:"digest" [ setting.tool; "hash-blob" ]))
  in
  Unix.unlink input;
  let text = String.trim result.out in
  match
    if result.status = WEXITED 0 && String.starts_with ~prefix:"b3:" text && String.length text = 67
    then Format_text.of_hex (String.sub text 3 64)
    else None
  with
  | Some raw -> raw
  | None ->
    fail ~expected:"b3: and 64 hexadecimal digits from hash-blob"
      ~seen:(status_text result.status ^ " " ^ result.out ^ result.err)
      ~evidence:(directory / "digest.err")

(* What the probe's fixtures hold, and so what the store and an entry may hold. *)

let previous_files =
  [ "result", "previous\n"; "statement", "test-statement 1\nclass pass\n"; "stderr", "";
    "stdout", "ok\n" ]
let current_files =
  [ "result", "\000\255payload"; "statement", "test-statement 1\nclass pass\n"; "stderr", "";
    "stdout", "ok\n" ]

type expected = {
  blobs : (string * string) list;  (* "b3:HEX" and the bytes of the blob *)
  hit : string;  (* the entry of a publication *)
  previous : string;  (* the entry that a replacement replaces *)
}

(* reuse.md, "Pass entry": header(2, 1), key, the files, and the hash of what precedes. *)
let entry setting ~directory files =
  let buffer = Buffer.create 512 in
  Format_binary.add_header buffer ~kind:2 ~version:Format_binary.pass_entry_version;
  Buffer.add_string buffer (Option.get (Format_text.of_hex key));
  Format_binary.add_list buffer
    (fun buffer (name, bytes) ->
      Format_binary.add_bstr buffer name;
      Format_binary.add_reference buffer
        { kind = Blob; size = String.length bytes; digest = digest setting ~directory bytes })
    files;
  let body = Buffer.contents buffer in
  body ^ digest setting ~directory body

let make_expected setting ~directory =
  let blobs =
    List.sort_uniq compare (List.map snd (previous_files @ current_files))
    |> List.map (fun bytes ->
      "b3:" ^ Format_text.hex (digest setting ~directory bytes), bytes)
  in
  { blobs;
    hit = entry setting ~directory current_files;
    previous = entry setting ~directory previous_files }

(* The layout of a fixture, as reuse.md, "Directory", and the store give it. *)

type index_state = Absent | Partial | Whole_index
type answer = Miss | Hit | Previous

(* What is inert in the fixture: the creations and publications in progress, to be compared
   before and after. *)
type staged = { path : string; device : int; inode : int; mode : int; bytes : string option }

let parent path = match String.rindex_opt path '/' with
  | Some at -> String.sub path 0 at
  | None -> ""

let base path = match String.rindex_opt path '/' with
  | Some at -> String.sub path (at + 1) (String.length path - at - 1)
  | None -> path

let layout expected ~fixture index_state answer =
  let entries = Host_files.list fixture in
  let find path = List.find_opt (fun (e : Host_files.entry) -> e.path = path) entries in
  let children path =
    List.filter_map
      (fun (e : Host_files.entry) -> if parent e.path = path then Some (base e.path) else None)
      entries
  in
  let refuse path expected seen = fail ~expected:(path ^ ": " ^ expected) ~seen ~evidence:fixture in
  let need path =
    match find path with
    | Some e -> e
    | None -> refuse path "an entry" "nothing"
  in
  let directory ?mode path =
    let e = need path in
    if e.kind <> Directory then refuse path "a directory" "something else";
    Option.iter
      (fun mode ->
        if e.mode <> mode then
          refuse path (Printf.sprintf "mode %04o" mode) (Printf.sprintf "mode %04o" e.mode))
      mode
  in
  let file path =
    let e = need path in
    if e.kind <> File then refuse path "a regular file" "something else";
    if e.mode <> 0o600 then refuse path "mode 0600" (Printf.sprintf "mode %04o" e.mode);
    read_file (fixture / path)
  in
  let only path names =
    let seen = children path in
    if List.sort compare seen <> List.sort compare names then
      refuse (if path = "" then "the fixture" else path)
        ("[" ^ String.concat " " names ^ "]") ("[" ^ String.concat " " seen ^ "]")
  in
  let staged = ref [] in
  let keep path bytes =
    let stat = Unix.lstat (fixture / path) in
    staged :=
      { path; device = stat.st_dev; inode = stat.st_ino; mode = stat.st_perm; bytes } :: !staged
  in
  let creations, ordinary =
    List.partition
      (fun name -> Format_pass_entry.creation ~name:"passes" name <> None)
      (children "")
  in
  let ordinary_expected =
    [ "previous"; "source"; "store" ] @ (if index_state = Absent then [] else [ "passes" ])
  in
  if List.sort compare ordinary <> List.sort compare ordinary_expected then
    refuse "the fixture" (String.concat " " ordinary_expected) (String.concat " " ordinary);
  List.iter
    (fun creation ->
      directory ~mode:0o700 creation;
      keep creation None;
      List.iter
        (fun part ->
          let path = creation / part in
          match part with
          | "format" ->
            let bytes = file path in
            if bytes <> "" && bytes <> Format_pass_entry.format then
              refuse path "an empty or whole format" (String.escaped bytes);
            keep path (Some bytes)
          | "entries" | "tmp" ->
            directory ~mode:0o700 path;
            only path [];
            keep path None
          | _ -> refuse path "format, entries or tmp" "another entry")
        (children creation))
    creations;
  if index_state <> Absent then begin
    directory ~mode:0o700 "passes";
    let parts = children "passes" in
    (match index_state with
     | Whole_index -> only "passes" [ "entries"; "format"; "tmp" ]
     | _ ->
       List.iter
         (fun part ->
           if not (List.mem part [ "entries"; "format"; "tmp" ]) then
             refuse ("passes/" ^ part) "no such entry" "an entry")
         parts);
    check_string ~evidence:fixture "passes/format" Format_pass_entry.format (file "passes/format");
    List.iter
      (fun (e : Host_files.entry) ->
        if String.starts_with ~prefix:"passes/" e.path then
          let relative = String.sub e.path 7 (String.length e.path - 7) in
          match Format_pass_entry.place relative with
          | Format_file -> ()
          | Entries | Temporaries -> directory ~mode:0o700 e.path
          | Shard "11" -> directory ~mode:0o700 e.path
          | Entry found when found = key && answer <> Miss -> ()
          | Provisional { key = found; _ } when found = key ->
            let bytes = file e.path in
            if not (String.starts_with ~prefix:bytes expected.hit) then
              refuse e.path "a prefix of the pass entry" (String.escaped bytes);
            keep e.path (Some bytes)
          | Shard _ | Entry _ | Provisional _ | Stray ->
            refuse e.path "no such entry for this answer" "an entry")
      entries;
    if answer <> Miss then begin
      let path = "passes/entries/11/" ^ key in
      let wanted = if answer = Hit then expected.hit else expected.previous in
      check_string ~evidence:(fixture / path) "the committed entry" wanted (file path)
    end
  end;
  only "store" [ "layout"; "objects"; "quarantine"; "tmp" ];
  check_string ~evidence:fixture "store/layout"
    "content-addressed-store layout 1\nalgorithm=b3\nencoding=none\n"
    (read_file (fixture / "store/layout"));
  only "store/objects" [ "blob"; "node"; "tree" ];
  only "store/objects/node" [];
  only "store/objects/tree" [];
  only "store/quarantine" [];
  only "store/tmp" [];
  directory "store/objects/blob";
  List.iter
    (fun shard ->
      let path = "store/objects/blob" / shard in
      directory path;
      List.iter
        (fun id ->
          match List.assoc_opt id expected.blobs with
          | Some bytes when String.length id = 67 && String.sub id 3 2 = shard ->
            check_string ~evidence:(fixture / path / id) "a whole object" ("HOBJ\000" ^ bytes)
              (read_file (fixture / path / id))
          | _ -> refuse (path / id) "a blob of the fixtures" "another object")
        (children path))
    (children "store/objects/blob");
  List.sort compare !staged

(* The operations of the probe. *)

type phase = {
  operation : string;  (* of `drive` *)
  word : string;  (* of the marks *)
  before : index_state * answer;
  after : answer;  (* a successful operation leaves the index whole *)
  says : string;  (* on standard output *)
}

let phase = function
  | "create" ->
    { operation = "open"; word = "opening"; before = Absent, Miss; after = Miss;
      says = "begin opening\nend opening\nopened\n" }
  | "open" ->
    { operation = "open"; word = "opening"; before = Partial, Miss; after = Miss;
      says = "begin opening\nend opening\nopened\n" }
  | ("publish" | "replace") as name ->
    { operation = "publish"; word = "publication";
      before = Whole_index, (if name = "replace" then Previous else Miss); after = Hit;
      says = "begin publication\nend publication\n" }
  | "lookup" ->
    { operation = "lookup"; word = "lookup"; before = Whole_index, Hit; after = Hit;
      says = "begin lookup\nend lookup\nhit\n" }
  | name -> failwith ("no phase " ^ name)

let phase_names = [ "create"; "open"; "publish"; "replace"; "lookup" ]

let drive ?mask ?mount setting ~directory ~fixture ~label operation =
  run ?mask ?mount ~directory ~label [ setting.probe; "drive"; operation; fixture ]

let expect_output ~directory ~label says result =
  check ~evidence:(directory / (label ^ ".err"))
    ~expected:(Printf.sprintf "status 0, %S and nothing on standard error" says)
    ~seen:(Printf.sprintf "%s, %S and %S" (status_text result.status) result.out result.err)
    (result.status = WEXITED 0 && result.out = says && result.err = "")

let says = function
  | "open" -> "begin opening\nend opening\nopened\n"
  | "publish" | "replace-seed" -> "begin publication\nend publication\n"
  | "hit" -> "begin lookup\nend lookup\nhit\n"
  | "miss" -> "begin lookup\nend lookup\nmiss\n"
  | "previous" -> "begin lookup\nend lookup\nprevious\n"
  | name -> failwith ("no output of " ^ name)

let answer_word = function Miss -> "miss" | Hit -> "hit" | Previous -> "previous"

(* One ordinary operation that succeeds. *)
let ordinary setting ~directory ~fixture ~label operation =
  expect_output ~directory ~label (says operation)
    (drive setting ~directory ~fixture ~label operation)

(* A lookup by another process gives [answer]. *)
let looks_up setting ~directory ~fixture ~label answer =
  expect_output ~directory ~label (says (answer_word answer))
    (drive setting ~directory ~fixture ~label "lookup")

(* A directory, made here, that holds the fixture of the phase. *)
let fixture_of setting ~directory name =
  let fixture = directory / "fixture" in
  Unix.mkdir fixture 0o700;
  let prepared = drive setting ~directory ~fixture ~label:"prepare" "prepare" in
  check ~evidence:(directory / "prepare.err") ~expected:"a fixture"
    ~seen:(status_text prepared.status ^ " " ^ prepared.err)
    (prepared.status = WEXITED 0 && prepared.err = "");
  let index = fixture / "passes" in
  let abandoned_creation () =
    Unix.mkdir (fixture / "passes.init.0") 0o700;
    write_file (fixture / "passes.init.0/format") ""
  in
  let abandoned_entry () = write_file (index / "tmp" / (key ^ ".0")) "" in
  (match name with
   | "create" -> abandoned_creation ()
   | _ ->
     ordinary setting ~directory ~fixture ~label:"setup-open" "open";
     (match name with
      | "open" ->
        Unix.rmdir (index / "entries");
        Unix.rmdir (index / "tmp")
      | "publish" -> abandoned_entry ()
      | "replace" ->
        ordinary setting ~directory ~fixture ~label:"seed" "replace-seed";
        abandoned_entry ()
      | "lookup" ->
        ordinary setting ~directory ~fixture ~label:"seed" "publish";
        abandoned_creation ();
        abandoned_entry ()
      | _ -> failwith ("no fixture for " ^ name)));
  fixture

(* A traced start. *)

type traced = {
  result : result;
  trace : string;
  events : Reader.event list;
  calls : Reader.call list;
}

let tracer_argv setting ~trace ~options ~operation ~fixture =
  [ setting.tracer; "--output"; trace; "--bytes"; "64" ] @ options
  @ [ "--"; setting.probe; "drive"; operation; fixture ]

let collect ~trace result =
  let events =
    try Reader.read trace
    with Failure message ->
      fail ~expected:"a trace" ~seen:(message ^ "; " ^ result.err) ~evidence:trace
  in
  { result; trace; events; calls = Reader.calls events "0" }

let rules list =
  List.concat_map (fun rule -> [ "--rule"; Reader.rule_text rule ]) list

(* Every call is recorded: a filtered trace could hide one before the mask is restored. The mask
   027 is not the 077 of the index, so that a wrong restoration shows. *)
let traced ?(with_rules = []) setting ~directory ~fixture operation =
  let trace = directory / "trace" in
  let result =
    run ~mask:0o027 ~directory ~label:"traced"
      (tracer_argv setting ~trace ~options:(rules with_rules) ~operation ~fixture)
  in
  collect ~trace result

(* The paths that a call names, a relative one under the directory of its descriptor. *)
let rec named : Reader.argument list -> string list = function
  | Descriptor (_, Some at) :: Text name :: rest ->
    (if name = "" then at else if Filename.is_relative name then at / name else name)
    :: named rest
  | Descriptor (_, Some at) :: rest -> at :: named rest
  | Text name :: rest when not (Filename.is_relative name) -> name :: named rest
  | _ :: rest -> named rest
  | [] -> []

let under directory path = path = directory || String.starts_with ~prefix:(directory ^ "/") path

let relative fixture path =
  if path = fixture then "."
  else if under fixture path then
    let skip = String.length fixture + 1 in
    String.sub path skip (String.length path - skip)
  else path

let is_rename name = name = "rename" || name = "renameat" || name = "renameat2"

(* The path of a call, relative to the fixture: the destination of a rename. *)
let path_of fixture (call : Reader.call) =
  let paths = named call.arguments in
  let paths = if is_rename call.name then List.rev paths else paths in
  match paths with
  | first :: _ -> relative fixture first
  | [] -> ""

let marks word (call : Reader.call) which =
  call.name = "write"
  &&
  match call.arguments with
  | Descriptor (1, _) :: Buffer (text, _) :: _ -> text = which ^ " " ^ word ^ "\n"
  | _ -> false

let marked (run : traced) word which =
  match List.filter (fun call -> marks word call which) run.calls with
  | [] -> None
  | [ call ] -> Some call.index
  | _ -> fail ~expected:("one mark " ^ which) ~seen:"several" ~evidence:run.trace

let returned_text = function
  | None -> "no return"
  | Some (Reader.Value n) -> Int64.to_string n
  | Some (Reader.Opened _) -> "a descriptor"
  | Some (Reader.Failed name) -> name

let succeeded (call : Reader.call) =
  match call.returned with
  | Some (Value _ | Opened _) -> true
  | Some (Failed _) | None -> false

let call_text (call : Reader.call) =
  Printf.sprintf "%s of %s giving %s" call.name (String.concat " " (named call.arguments))
    (returned_text call.returned)

let number (call : Reader.call) at =
  match List.nth_opt call.arguments at with
  | Some (Reader.Number n) -> Some (Int64.to_int n)
  | _ -> None

let is_mask (call : Reader.call) set previous =
  call.name = "umask" && number call 0 = Some set
  && call.returned = Some (Value (Int64.of_int previous))

(* The reads of one file ask for no more than [limit] bytes in all. *)
let bounded ~evidence ~limit reads =
  check ~evidence ~expected:"a read" ~seen:"none" (reads <> []);
  ignore
    (List.fold_left
       (fun got (call : Reader.call) ->
         let asked =
           match call.name, number call 2 with
           | ("read" | "pread64"), Some asked -> asked
           | _ ->
             fail ~expected:"a read whose length the trace shows" ~seen:(call_text call)
               ~evidence
         in
         check ~evidence
           ~expected:(Printf.sprintf "at most %d bytes asked after %d read" limit got)
           ~seen:(string_of_int asked) (asked <= limit - got);
         match call.returned with
         | Some (Value n) -> got + Int64.to_int n
         | _ -> got)
       0 reads)

(* The baseline of a phase. *)

(* linux/openat2.h and fcntl.h. *)
let resolve_no_xdev = 0x01L
let resolve_no_symlinks = 0x04L
let resolve_beneath = 0x08L
let access_mode = 0o3L
let o_nonblock = 0o4000L
let o_directory = 0o200000L
let o_cloexec = 0o2000000L

let has bits value = Int64.logand value bits = bits

(* reuse.md, "The directory". "Every openat2 of this document asks the same of the kernel:
   RESOLVE_BENEATH, RESOLVE_NO_SYMLINKS and RESOLVE_NO_XDEV, [...] and the mode 0". "A directory
   is opened as one, with O_DIRECTORY: tmp, entries and entries/HH", which W2 and W5 open. "A file
   is opened to read and without blocking, with O_NONBLOCK: format at O3 as an entry at L1". *)
let asked_of_openat2 ~evidence step (call : Reader.call) =
  let directory =
    match step with
    | "O3" | "L1" -> false
    | "W2" | "W5" -> true
    | _ -> failwith ("reuse.md gives no openat2 to " ^ step)
  in
  match List.nth_opt call.arguments 2 with
  | Some (Reader.Open_how { flags; mode; resolve }) ->
    let resolution =
      List.fold_left Int64.logor 0L [ resolve_beneath; resolve_no_symlinks; resolve_no_xdev ]
    in
    check ~evidence
      ~expected:
        (step ^ " openat2: flags "
         ^ (if directory then "with O_DIRECTORY" else "to read, with O_NONBLOCK")
         ^ ", mode 0, resolve with BENEATH, NO_SYMLINKS and NO_XDEV")
      ~seen:(Printf.sprintf "%s asked as %Lu/%Lu/%Lu" (call_text call) flags mode resolve)
      ((if directory then has o_directory flags
        else Int64.logand flags access_mode = 0L && has o_nonblock flags)
       && mode = 0L
       && has resolution resolve)
  | _ ->
    fail ~expected:(step ^ " openat2 with its flags, mode and resolution") ~seen:(call_text call)
      ~evidence

(* "Every descriptor that Test_passes opens is closed on execution, O_CLOEXEC". *)
let closed_on_execution ~evidence (call : Reader.call) =
  let flags =
    match call.name, List.nth_opt call.arguments 2 with
    | "openat", Some (Reader.Number flags) -> Some flags
    | "openat2", Some (Reader.Open_how { flags; _ }) -> Some flags
    | _ -> None
  in
  check ~evidence ~expected:"a descriptor closed on execution (O_CLOEXEC)"
    ~seen:(match flags with
      | Some flags -> Printf.sprintf "%s with flags %Lu" (call_text call) flags
      | None -> call_text call)
    (match flags with Some flags -> has o_cloexec flags | None -> false)

(* The paths, relative to the fixture, that reuse.md gives the calls of a step, in order. *)
let paths_of step call =
  let entry = "passes/entries/11/" ^ key and first = "passes/tmp/" ^ key ^ ".0" in
  let second = "passes/tmp/" ^ key ^ ".1" and creation = "passes.init.1" in
  match step, call with
  | "N1", "mkdir" -> [ "passes.init.0"; creation ]
  | "N2", ("openat" | "write" | "fsync" | "close") -> [ creation ^ "/format" ]
  | "N3", "mkdir" -> [ creation ^ "/entries"; creation ^ "/tmp" ]
  | "N4", ("openat" | "fsync" | "close") -> [ creation ]
  | "N5", "rename" -> [ "passes" ]
  | "N6", ("openat" | "fsync" | "close") -> [ "." ]
  | "O1", "newfstatat" -> [ "passes" ]
  | "O3", "openat" -> [ "passes" ]
  | "O3", ("openat2" | "fstat" | "read") -> [ "passes/format" ]
  | "O3", "close" -> [ "passes/format"; "passes" ]
  | "O4", "mkdir" -> [ "passes/entries"; "passes/tmp" ]
  | "O5", ("openat" | "fsync" | "close") -> [ "passes" ]
  | "W2", "openat" -> [ "passes" ]
  | "W2", "openat2" -> [ "passes/tmp"; "passes/entries" ]
  | "W3", "openat" -> [ first; second ]
  | "W4", ("write" | "fsync" | "close") -> [ second ]
  | "W5", ("mkdirat" | "openat2") -> [ "passes/entries/11" ]
  | "W6", "renameat2" -> [ entry ]
  | "W7", "fsync" -> [ "passes/entries/11" ]
  | "W8", "fsync" -> [ "passes/entries" ]
  | "W9", "close" -> [ "passes"; "passes/entries"; "passes/entries/11"; "passes/tmp" ]
  | "L1", "openat" -> [ "passes" ]
  | "L1", "openat2" -> [ entry ]
  | "L2", ("fstat" | "read") -> [ entry ]
  | "L2", "close" -> [ entry; "passes" ]
  | _ -> failwith ("reuse.md gives no path for " ^ step ^ " " ^ call)

type reached = { site : Sites.site; at : string  (* the path of its call *) }

(* The calls of the span are those of the table: here, their paths, what they return and what
   reuse.md says of the mask, which the table puts outside. *)
let examine setting name (run : traced) ~fixture =
  let phase = phase name and evidence = run.trace in
  let index = fixture / "passes" and store = fixture / "store" in
  check ~evidence ~expected:"one process" ~seen:"more"
    (List.length (List.filter (function Reader.Process _ -> true | _ -> false) run.events) = 1);
  let mark which =
    match marked run phase.word which with
    | Some found -> found
    | None -> fail ~expected:("the mark " ^ which) ~seen:"none" ~evidence
  in
  let opening = mark "begin" and closing = mark "end" in
  let between =
    List.filter (fun (c : Reader.call) -> c.index > opening && c.index < closing) run.calls
  in
  let touches directory (c : Reader.call) = List.exists (under directory) (named c.arguments) in
  (* A creation and an opening are all that lies between the marks. A publication and a lookup
     lie between the store's own calls: from the first call on the index to the last before the
     next one on the store. *)
  let span =
    match name with
    | "create" | "open" -> between
    | _ ->
      let rec from = function
        | c :: _ as rest when touches index c -> rest
        | _ :: rest -> from rest
        | [] -> []
      in
      let rec upto = function
        | c :: rest when not (touches store c) -> c :: upto rest
        | _ -> []
      in
      upto (from between)
  in
  let first, last =
    match span, List.rev span with
    | (first : Reader.call) :: _, (last : Reader.call) :: _ -> first.index, last.index
    | _ -> fail ~expected:"calls on the index between the marks" ~seen:"none" ~evidence
  in
  List.iter
    (fun (c : Reader.call) ->
      if (c.index < first || c.index > last) && touches index c then
        fail ~expected:"no call on the index outside the sequence" ~seen:(call_text c) ~evidence)
    between;
  let sites =
    match
      Sites.align setting.table ~outside:setting.outside ~phase:name ~role:"probe"
        ~span:(Between { first; last }) ~calls:run.calls
    with
    | Ok sites -> sites
    | Error difference ->
      fail ~expected:difference.expected ~seen:difference.seen ~evidence
  in
  let call_at index = List.find (fun (c : Reader.call) -> c.index = index) run.calls in
  let reached =
    List.map (fun (site : Sites.site) -> { site; at = path_of fixture (call_at site.index) }) sites
  in
  let of_step step call =
    List.filter_map
      (fun (site : Sites.site) ->
        if site.step = step && site.call = call then Some (call_at site.index) else None)
      sites
  in
  let steps =
    List.sort_uniq compare (List.map (fun (site : Sites.site) -> site.step, site.call) sites)
  in
  List.iter
    (fun (step, call) ->
      let seen = List.map (path_of fixture) (of_step step call) in
      let expected = paths_of step call in
      let expected, seen =
        match step, call with
        | ("N3" | "O4"), "mkdir" | "W9", "close" ->
          List.sort compare expected, List.sort compare seen
        | _, ("read" | "write") -> List.map (fun _ -> List.hd expected) seen, seen
        | _ -> expected, seen
      in
      check ~evidence
        ~expected:(step ^ " " ^ call ^ " on " ^ String.concat " " expected)
        ~seen:(String.concat " " seen) (expected = seen))
    steps;
  let results step call expected =
    let seen = List.map (fun (c : Reader.call) ->
        match c.returned with
        | Some (Failed name) -> name
        | Some _ -> "ok"
        | None -> "no return") (of_step step call)
    in
    check ~evidence
      ~expected:(step ^ " " ^ call ^ " giving " ^ String.concat " " expected)
      ~seen:(String.concat " " seen) (seen = expected)
  in
  (match name with
   | "create" -> results "N1" "mkdir" [ "EEXIST"; "ok" ]
   | "publish" | "replace" ->
     results "W3" "openat" [ "EEXIST"; "ok" ];
     results "W5" "mkdirat" [ (if name = "publish" then "ok" else "EEXIST") ];
     let exclusive = 0o100 lor 0o200 in
     List.iter
       (fun c ->
         check ~evidence ~expected:"an entry created new (O_CREAT, O_EXCL)" ~seen:(call_text c)
           (match number c 2 with
            | Some flags -> flags land exclusive = exclusive
            | None -> false))
       (of_step "W3" "openat");
     List.iter
       (fun (c : Reader.call) ->
         check ~evidence ~expected:"a rename from the provisional entry, flags 0"
           ~seen:(call_text c)
           (List.map (relative fixture) (named c.arguments)
            = [ "passes/tmp/" ^ key ^ ".1"; "passes/entries/11/" ^ key ]
            && number c 4 = Some 0))
       (of_step "W6" "renameat2")
   | _ -> ());
  List.iter
    (fun (step, call) ->
      if call = "openat2" then List.iter (asked_of_openat2 ~evidence step) (of_step step call);
      if call = "openat" || call = "openat2" then
        List.iter (closed_on_execution ~evidence) (of_step step call))
    steps;
  if of_step "O3" "read" <> [] then bounded ~evidence ~limit:26 (of_step "O3" "read");
  if name = "lookup" then
    List.iter
      (fun (c : Reader.call) ->
        let writes =
          List.exists (fun prefix -> String.starts_with ~prefix c.name)
            [ "mkdir"; "rename"; "unlink"; "write"; "pwrite"; "truncate"; "ftruncate" ]
        in
        check ~evidence ~expected:"a lookup that writes nothing in the index" ~seen:(call_text c)
          (not (writes && touches index c)))
      between;
  (* reuse.md: the mask 077 is set and given back, after O1 and after O4, or before W3 and after
     W5; a lookup sets none. *)
  let masks = List.filter (fun (c : Reader.call) -> c.name = "umask") between in
  (match name, masks with
   | "lookup", [] -> ()
   | "lookup", _ -> fail ~expected:"no umask" ~seen:"umask" ~evidence
   | _, [ set; restore ] when is_mask set 0o077 0o027 && is_mask restore 0o027 0o077 ->
     let indexes steps =
       List.filter_map
         (fun (site : Sites.site) ->
           if List.mem site.step steps then Some site.index else None)
         sites
     in
     let after_set, before_first, after_last, before_restore_end =
       match name with
       | "create" -> [ "O1" ], [ "N1" ], [ "O4" ], []
       | "open" -> [ "O1" ], [ "O3" ], [ "O4" ], [ "O5" ]
       | _ -> [ "W2" ], [ "W3" ], [ "W5" ], [ "W6" ]
     in
     let largest = List.fold_left max 0 and smallest = List.fold_left min closing in
     check ~evidence ~expected:"umask(077) and umask(027) at their steps" ~seen:"elsewhere"
       (set.index > largest (indexes after_set)
        && set.index < smallest (indexes before_first)
        && restore.index > largest (indexes after_last)
        && restore.index < smallest (indexes before_restore_end))
   | _ ->
     fail ~expected:"umask(077) saving 027, then umask(027) restoring it"
       ~seen:(String.concat ", " (List.map (fun c ->
           Printf.sprintf "umask %s returning %s"
             (match number c 0 with Some n -> string_of_int n | None -> "?")
             (returned_text c.returned)) masks))
       ~evidence);
  reached

(* The baseline of a phase is made once, in WORK/shared, by the first case that needs it. *)
let baseline setting memo expected_of ~shared name =
  match Hashtbl.find_opt memo name with
  | Some (Ok reached) -> reached
  | Some (Error reason) ->
    fail ~expected:("the baseline of " ^ name) ~seen:reason ~evidence:(shared / name)
  | None ->
    let make () =
      let directory = shared / name in
      Unix.mkdir directory 0o700;
      let expected = expected_of ~shared in
      let phase = phase name in
      let fixture = fixture_of setting ~directory name in
      let index_state, answer = phase.before in
      let before = layout expected ~fixture index_state answer in
      let run = traced setting ~directory ~fixture phase.operation in
      expect_output ~directory ~label:"traced" phase.says run.result;
      let after = layout expected ~fixture Whole_index phase.after in
      check ~evidence:fixture ~expected:"abandoned staging unchanged" ~seen:"changed"
        (before = after);
      if name = "publish" || name = "replace" then
        looks_up setting ~directory ~fixture ~label:"independent-lookup" Hit;
      examine setting name run ~fixture
    in
    (match make () with
     | reached ->
       Hashtbl.add memo name (Ok reached);
       reached
     | exception exception_ ->
       Hashtbl.add memo name (Error (Printexc.to_string exception_));
       raise exception_)

(* A fault at one site. *)

type fault = Eio | Killed

(* The one call to which [rule] was applied. *)
let applied (run : traced) (rule : Reader.rule) =
  let found =
    List.filter_map
      (function
        | Reader.Applied { index; rule = other; _ } when other = rule -> Some index
        | _ -> None)
      run.events
  in
  match found with
  | [ index ] -> List.find (fun (c : Reader.call) -> c.index = index) run.calls
  | _ ->
    fail ~expected:("the rule " ^ Reader.rule_text rule ^ " applied once")
      ~seen:(string_of_int (List.length found) ^ " times; " ^ run.result.err) ~evidence:run.trace

(* reuse.md: the second umask of a sequence is the first call after one that failed. *)
(* The masks are those of the sequence: a publication opens the index before its mark, with a
   pair of its own. *)
let mask_follows (run : traced) word (failed : Reader.call) =
  let opening = Option.value ~default:0 (marked run word "begin") in
  let masks =
    List.filter (fun (c : Reader.call) -> c.name = "umask" && c.index > opening) run.calls
  in
  let next = List.find_opt (fun (c : Reader.call) -> c.index > failed.index) run.calls in
  check ~evidence:run.trace ~expected:"umask(027) as the first call after the failed one"
    ~seen:(match next with Some c -> call_text c | None -> "no call")
    (match masks, next with
     | [ set; restore ], Some next ->
       is_mask set 0o077 0o027 && set.index < failed.index && restore.index = next.index
       && is_mask next 0o027 0o077
     | _ -> false)

let commit_steps = function
  | "create" -> [ "N6"; "O3"; "O4"; "O5" ]
  | "publish" | "replace" -> [ "W7"; "W8"; "W9" ]
  | _ -> []

let interrupt setting expected name (reached : reached) fault ~directory =
  let phase = phase name and site = reached.site in
  let fixture = fixture_of setting ~directory name in
  let before_index, before_answer = phase.before in
  let before = layout expected ~fixture before_index before_answer in
  let rule =
    Sites.rule site
      (match fault with Eio -> Error "EIO" | Killed -> Kill) At_entry
  in
  let run = traced ~with_rules:[ rule ] setting ~directory ~fixture phase.operation in
  let evidence = run.trace in
  let call = applied run rule in
  let publication = name = "publish" || name = "replace" in
  check ~evidence
    ~expected:(Printf.sprintf "%s on %s" site.call reached.at)
    ~seen:(call_text call)
    (call.name = site.call && path_of fixture call = reached.at);
  let ended = marked run phase.word "end" <> None in
  (match fault with
   | Eio ->
     check ~evidence ~expected:"EIO there and a driver that returns" ~seen:(call_text call)
       (call.returned = Some (Failed "EIO") && ended);
     if List.mem site.step [ "N1"; "N2"; "N3"; "N4"; "N5"; "N6"; "O3"; "O4"; "W3"; "W4"; "W5" ]
     then mask_follows run phase.word call;
     (* For every call of a creation the path is PASSES. *)
     let at = if site.step.[0] = 'N' then "passes" else reached.at in
     let path = if at = "." then fixture else fixture / at in
     let message = "error pass-index " ^ path ^ ": Input/output error\n" in
     check ~evidence:(directory / "traced.err")
       ~expected:(Printf.sprintf "status 1 and %S" message)
       ~seen:(Printf.sprintf "%s and %S" (status_text run.result.status) run.result.err)
       (run.result.status = WEXITED 1 && run.result.err = message)
   | Killed ->
     let last = List.fold_left (fun _ (c : Reader.call) -> Some c.index) None run.calls in
     check ~evidence ~expected:"the process killed at the entry, its last call"
       ~seen:(call_text call ^ ", " ^ status_text run.result.status)
       (run.result.status = WEXITED 137 && call.returned = None && last = Some call.index
        && not ended));
  let committed =
    List.exists
      (fun (c : Reader.call) ->
        is_rename c.name && succeeded c
        && List.mem (path_of fixture c) [ "passes"; "passes/entries/11/" ^ key ])
      run.calls
  in
  let expected_commit = List.mem site.step (commit_steps name) in
  check ~evidence
    ~expected:(if expected_commit then "committed" else "not committed")
    ~seen:(if committed then "committed" else "not committed")
    (committed = expected_commit);
  let staged =
    List.exists
      (fun (c : Reader.call) ->
        let at = path_of fixture c in
        succeeded c
        && (c.name = "mkdir" && Format_pass_entry.creation ~name:"passes" at <> None
            || c.name = "openat" && under "passes/tmp" at && at <> "passes/tmp"))
      run.calls
  in
  let index_state = if committed then Whole_index else before_index in
  let answer = if committed && publication then Hit else before_answer in
  let after = layout expected ~fixture index_state answer in
  if fault = Killed && staged && not committed then begin
    let left = if name = "create" then "passes.init.1" else "passes/tmp/" ^ key ^ ".1" in
    let others = List.filter (fun s -> not (under left s.path)) after in
    check ~evidence:fixture ~expected:("the abandoned " ^ left) ~seen:"not once"
      (List.length (List.filter (fun s -> s.path = left) after) = 1);
    check ~evidence:fixture ~expected:"other staging unchanged" ~seen:"changed" (before = others)
  end else
    check ~evidence:fixture ~expected:"staging unchanged" ~seen:"changed" (before = after);
  let answer =
    if publication then begin
      looks_up setting ~directory ~fixture ~label:"separate-lookup" answer;
      ordinary setting ~directory ~fixture ~label:"retry" "publish";
      looks_up setting ~directory ~fixture ~label:"retry-lookup" Hit;
      Hit
    end else begin
      ordinary setting ~directory ~fixture ~label:"retry" "open";
      looks_up setting ~directory ~fixture ~label:"retry-lookup" answer;
      answer
    end
  in
  let recovered = layout expected ~fixture Whole_index answer in
  check ~evidence:fixture ~expected:"recovery that leaves the staging alone" ~seen:"changed"
    (after = recovered)

(* What a symbolic link or a mount at a name of the index does to an operation: reuse.md, "Under
   it no link is followed" and "A mount inside the index is the failure of the call that meets
   it". These show what the numbers of an openat2, which [examine] asserts, are for. *)
let refusals setting name ~directory expected =
  let sub label =
    let directory = directory / label in
    Unix.mkdir directory 0o700;
    directory
  in
  let refused ~directory ~result message =
    check ~evidence:(directory / "refused.err")
      ~expected:(Printf.sprintf "status 1 and %S" message)
      ~seen:(Printf.sprintf "%s and %S" (status_text result.status) result.err)
      (result.status = WEXITED 1 && result.err = message)
  in
  let entry = "passes/entries/11/" ^ key in
  match name with
  | "lookup" ->
    List.iter
      (fun (label, make) ->
        let directory = sub label in
        let fixture = fixture_of setting ~directory "lookup" in
        Unix.unlink (fixture / entry);
        make directory (fixture / entry);
        refused ~directory
          ~result:(drive setting ~directory ~fixture ~label:"refused" "lookup")
          ("error pass-index-corrupt " ^ (fixture / entry) ^ ": not a regular file\n"))
      [ "pipe", (fun _ path -> Unix.mkfifo path 0o600);
        "link", (fun directory path ->
          write_file (directory / "elsewhere") expected.hit;
          Unix.symlink (directory / "elsewhere") path) ]
  | "publish" ->
    List.iter
      (fun (label, at) ->
        List.iter
          (fun mounted ->
            let directory = sub (label ^ if mounted then "-mount" else "-link") in
            let fixture = fixture_of setting ~directory "publish" in
            let path = fixture / at and target = directory / "target" in
            Unix.mkdir target 0o700;
            (* The abandoned entry of the fixture is under tmp. *)
            if at = "passes/tmp" then Unix.unlink (path / (key ^ ".0"));
            if at = "passes/entries/11" then Unix.mkdir path 0o700;
            let mount =
              if mounted then Some (target, path)
              else (Unix.rmdir path; Unix.symlink target path; None)
            in
            refused ~directory
              ~result:(drive ?mount setting ~directory ~fixture ~label:"refused" "publish")
              ("error pass-index " ^ path ^ ": "
               ^ (if mounted then "Invalid cross-device link"
                  else "Too many levels of symbolic links") ^ "\n");
            check ~evidence:target ~expected:"nothing written where it leads"
              ~seen:(String.concat " " (Suite.entries target)) (Suite.entries target = []))
          [ false; true ])
      [ "tmp", "passes/tmp"; "entries", "passes/entries"; "shard", "passes/entries/11" ]
  | _ -> ()

(* Two creators: the first is held at its rename until the second has made the index. *)
let race setting memo expected_of ~shared directory =
  let reached = baseline setting memo expected_of ~shared "create" in
  let expected = expected_of ~shared in
  let rename =
    match List.filter (fun r -> r.site.step = "N5" && r.site.call = "rename") reached with
    | [ one ] -> one
    | _ -> fail ~expected:"one rename at N5" ~seen:"not one" ~evidence:(shared / "create")
  in
  let fixture = fixture_of setting ~directory "create" in
  let before = layout expected ~fixture Absent Miss in
  let trace = directory / "trace" in
  let rule = Sites.rule rename.site (Hold "n5") At_entry in
  let reading, writing = Unix.pipe ~cloexec:true () in
  let command text =
    ignore (Unix.write_substring writing text 0 (String.length text))
  in
  let child =
    spawn ~mask:0o027 ~stdin:reading ~directory ~label:"traced"
      (tracer_argv setting ~trace ~options:([ "--control" ] @ rules [ rule ]) ~operation:"open"
         ~fixture)
  in
  Unix.close reading;
  let result =
    Fun.protect
      ~finally:(fun () -> Unix.close writing)
      (fun () ->
        let held () =
          if Sys.file_exists trace
             && List.exists (fun line -> String.starts_with ~prefix:"held n5 " line)
                  (String.split_on_char '\n' (read_file trace))
          then Some true
          else Option.map (fun _ -> false) (poll child)
        in
        let until = Host_clock.after (Host_clock.now ()) limit_ms in
        (match Host_clock.look ~every_ms:5 ~until held with
         | Some { value = true; _ } -> ()
         | Some { value = false; _ } ->
           fail ~expected:"a creator held at N5" ~seen:"a creator that ended" ~evidence:trace
         | None ->
           kill_and_collect child;
           fail ~expected:"a creator held at N5" ~seen:"none within 15 s" ~evidence:trace);
        match
          check ~evidence:fixture ~expected:"the first creator's directory and no index"
            ~seen:"otherwise"
            (Sys.file_exists (fixture / "passes.init.1/tmp")
             && not (Sys.file_exists (fixture / "passes")));
          ordinary setting ~directory ~fixture ~label:"contender" "open"
        with
        | () ->
          command "release n5\n";
          finish ~directory ~label:"traced" child
        | exception exception_ ->
          kill_and_collect child;
          raise exception_)
  in
  let run = collect ~trace result in
  expect_output ~directory ~label:"traced" (says "open") run.result;
  let lost = applied run rule in
  check ~evidence:trace ~expected:"a rename that lost the race (ENOTEMPTY or EEXIST)"
    ~seen:(call_text lost)
    (lost.returned = Some (Failed "ENOTEMPTY") || lost.returned = Some (Failed "EEXIST"));
  let after = layout expected ~fixture Whole_index Miss in
  check ~evidence:fixture ~expected:"no directory left by the loser" ~seen:"a change"
    (before = after)

let mounted setting ~directory at_entry =
  let fixture = fixture_of setting ~directory "lookup" in
  let entry = fixture / ("passes/entries/11/" ^ key) in
  let target =
    if at_entry then begin
      Unix.rename entry (directory / "original-entry");
      Unix.mkdir entry 0o700;
      entry
    end else fixture / "passes/entries/11"
  in
  let source = directory / "mount-source" in
  Unix.mkdir source 0o700;
  let result =
    drive ~mount:(source, target) setting ~directory ~fixture ~label:"mounted" "lookup"
  in
  let message = "error pass-index " ^ entry ^ ": Invalid cross-device link\n" in
  check ~evidence:(directory / "mounted.err")
    ~expected:(Printf.sprintf "status 1 and %S" message)
    ~seen:(Printf.sprintf "%s and %S" (status_text result.status) result.err)
    (result.status = WEXITED 1 && result.err = message)

let interrupted_cleanup setting memo expected_of ~shared directory =
  let reached = baseline setting memo expected_of ~shared "publish" in
  let expected = expected_of ~shared in
  let sync =
    match List.filter (fun r -> r.site.step = "W4" && r.site.call = "fsync") reached with
    | [ one ] -> one
    | _ -> fail ~expected:"one fsync at W4" ~seen:"not one" ~evidence:(shared / "publish")
  in
  let fail_sync = Sites.rule sync.site (Error "EIO") At_entry in
  let provisional = "passes/tmp/" ^ key ^ ".1" in
  let make label =
    let directory = directory / label in
    Unix.mkdir directory 0o700;
    directory, fixture_of setting ~directory "publish"
  in
  let removals (run : traced) = List.filter (fun (c : Reader.call) -> c.name = "unlinkat") run.calls in
  let check_sync (run : traced) fixture =
    let call = applied run fail_sync in
    check ~evidence:run.trace ~expected:("EIO at the fsync of " ^ provisional)
      ~seen:(call_text call)
      (path_of fixture call = provisional && call.returned = Some (Failed "EIO")
       && marked run "publication" "end" <> None);
    call
  in
  (* The removal is on the failing path alone: find its rank first. *)
  let rank =
    let directory, fixture = make "ordinal" in
    let run = traced ~with_rules:[ fail_sync ] setting ~directory ~fixture "publish" in
    ignore (check_sync run fixture);
    let found =
      List.mapi (fun at (c : Reader.call) -> at + 1, c) (removals run)
      |> List.filter (fun (_, c) -> path_of fixture c = provisional)
    in
    match found with
    | [ at, call ] when run.result.status = WEXITED 1 && succeeded call -> at
    | _ ->
      fail ~expected:"one removal of the provisional entry, and status 1"
        ~seen:(status_text run.result.status) ~evidence:run.trace
  in
  let directory, fixture = make "interrupted" in
  let before = layout expected ~fixture Whole_index Miss in
  let interrupt_removal : Reader.rule =
    { place = fail_sync.place; call = "unlinkat"; occurrence = rank; action = Error "EINTR";
      moment = At_entry }
  in
  let run =
    traced ~with_rules:[ fail_sync; interrupt_removal ] setting ~directory ~fixture "publish"
  in
  let synced = check_sync run fixture in
  let interrupted = applied run interrupt_removal in
  check ~evidence:run.trace ~expected:("EINTR at the removal of " ^ provisional)
    ~seen:(call_text interrupted)
    (path_of fixture interrupted = provisional && interrupted.returned = Some (Failed "EINTR"));
  mask_follows run "publication" synced;
  let message =
    "error pass-index " ^ (fixture / provisional) ^ ": Input/output error\n"
  in
  check ~evidence:(directory / "traced.err")
    ~expected:(Printf.sprintf "status 1 and the first error %S" message)
    ~seen:(Printf.sprintf "%s and %S" (status_text run.result.status) run.result.err)
    (run.result.status = WEXITED 1 && run.result.err = message);
  looks_up setting ~directory ~fixture ~label:"separate-lookup" Miss;
  let after = layout expected ~fixture Whole_index Miss in
  check ~evidence:fixture ~expected:"no provisional entry left" ~seen:"a change" (before = after)

let restrictive_umask setting expected_of ~shared directory kind =
  let expected = expected_of ~shared in
  let fixture, operation, answer =
    match kind with
    | `Create -> fixture_of setting ~directory "create", "open", Miss
    | `Shard | `Replacement ->
      (* The blobs are put with the usual mask, to look at the modes of the index alone. *)
      let fixture = fixture_of setting ~directory "lookup" in
      if kind = `Shard then begin
        Unix.unlink (fixture / ("passes/entries/11/" ^ key));
        Unix.rmdir (fixture / "passes/entries/11")
      end;
      fixture, "publish", Hit
  in
  expect_output ~directory ~label:"restrictive" (says operation)
    (drive ~mask:0o200 setting ~directory ~fixture ~label:"restrictive" operation);
  ignore (layout expected ~fixture Whole_index answer);
  looks_up setting ~directory ~fixture ~label:"separate-lookup" answer

(* reuse.md, L2: one byte more, at most, than the length that the names give an entry. *)
let oversized setting ~directory =
  let fixture = fixture_of setting ~directory "lookup" in
  let entry = fixture / ("passes/entries/11/" ^ key) in
  let expanded = drive setting ~directory ~fixture ~label:"expand" "expand" in
  check ~evidence:(directory / "expand.err") ~expected:"the entry expanded"
    ~seen:(status_text expanded.status ^ " " ^ expanded.err) (expanded.status = WEXITED 0);
  let size = (Unix.stat entry).st_size in
  check ~evidence:entry ~expected:"an entry of 64 MiB" ~seen:(string_of_int size)
    (size = 64 * 1024 * 1024);
  let run = traced setting ~directory ~fixture "lookup" in
  let message = "error pass-index-corrupt " ^ entry ^ ": trailing bytes\n" in
  check ~evidence:(directory / "traced.err")
    ~expected:(Printf.sprintf "status 1 and %S" message)
    ~seen:(Printf.sprintf "%s and %S" (status_text run.result.status) run.result.err)
    (run.result.status = WEXITED 1 && run.result.err = message);
  let on_entry (c : Reader.call) = List.mem entry (named c.arguments) in
  check ~evidence:run.trace ~expected:"no mapping of the entry" ~seen:"an mmap"
    (not (List.exists (fun (c : Reader.call) -> c.name = "mmap" && on_entry c) run.calls));
  let limit = Format_pass_entry.length (List.map fst current_files) + 1 in
  check ~evidence:run.trace ~expected:"a bound of 286 bytes" ~seen:(string_of_int limit)
    (limit = 286);
  bounded ~evidence:run.trace ~limit
    (List.filter
       (fun (c : Reader.call) ->
         on_entry c
         && List.mem c.name [ "read"; "pread64"; "readv"; "preadv"; "preadv2" ])
       run.calls)

(* The cases. *)

let fault_suffix = function Eio -> ": EIO" | Killed -> ": killed"

let cases = function
  | [ tracer; tables; probe; tool ] ->
    let table = Sites.read ~tables ~name:"passes" in
    let outside = Sites.read_outside ~tables in
    if List.sort compare (Sites.phases table) <> List.sort compare phase_names then
      failwith (table.file ^ ": the phases are not " ^ String.concat ", " phase_names);
    if List.exists (fun (line : Sites.line) -> line.expectation = Ignored) table.lines then
      failwith (table.file ^ ": no failure of this sequence is ignored (reuse.md)");
    let setting = { tracer; probe; tool; table; outside } in
    let memo = Hashtbl.create 8 and made = ref None in
    let expected_of ~shared =
      match !made with
      | Some expected -> expected
      | None ->
        let expected = make_expected setting ~directory:shared in
        made := Some expected;
        expected
    in
    let baseline = baseline setting memo expected_of in
    let baselines =
      List.map
        (fun name : Suite.case ->
          { name = name ^ " baseline follows reuse.md";
            run =
              (fun ~shared directory ->
                ignore (baseline ~shared name);
                refusals setting name ~directory (expected_of ~shared)) })
        phase_names
    in
    let of_site name (case, title) fault : Suite.case =
      { name = title ^ fault_suffix fault;
        run =
          (fun ~shared directory ->
            let reached = baseline ~shared name in
            let sites =
              Sites.sites_of table case (List.map (fun r -> r.site) reached)
              |> List.map (fun site -> List.find (fun r -> r.site = site) reached)
            in
            check ~evidence:(shared / name / "trace")
              ~expected:(title ^ " reached by the baseline") ~seen:"no such call" (sites <> []);
            let expected = expected_of ~shared in
            List.iteri
              (fun at site ->
                let directory =
                  match case with
                  | Sites.Each _ ->
                    let directory = directory / string_of_int (at + 1) in
                    Unix.mkdir directory 0o700;
                    directory
                  | _ -> directory
                in
                interrupt setting expected name site fault ~directory)
              sites) }
    in
    let sites =
      List.concat_map
        (fun name ->
          Sites.cases table ~phase:name
          |> List.filter (fun (case, _) -> case <> Sites.Baseline)
          |> List.concat_map (fun case ->
            [ of_site name case Eio; of_site name case Killed ]))
        (Sites.phases table)
    in
    let case name run : Suite.case = { name; run } in
    let alone name run = case name (fun ~shared:_ directory -> run directory) in
    let masked name kind =
      case name (fun ~shared directory ->
        restrictive_umask setting expected_of ~shared directory kind)
    in
    baselines @ sites
    @ [ case "two creators race at N5" (fun ~shared directory ->
          race setting memo expected_of ~shared directory);
        alone "lookup refuses a mount within the index" (fun directory ->
          mounted setting ~directory false);
        alone "lookup refuses a mount at the entry name" (fun directory ->
          mounted setting ~directory true);
        case "publication retries interrupted removal of a provisional entry"
          (fun ~shared directory ->
            interrupted_cleanup setting memo expected_of ~shared directory);
        masked "index creation sets exact modes with a restrictive umask" `Create;
        masked "publication sets exact shard modes with a restrictive umask" `Shard;
        masked "replacement sets the exact entry mode with a restrictive umask" `Replacement;
        alone "L2 reads at most 286 bytes of a 64 MiB entry" (fun directory ->
          oversized setting ~directory) ]
  | _ -> invalid_arg "passes takes TRACER TABLES PROBE CAS-TEST-TOOL"

let suite : Suite.t =
  { name = "passes";
    arguments = [ "TRACER"; "TABLES"; "PROBE"; "CAS-TEST-TOOL" ];
    cases }
