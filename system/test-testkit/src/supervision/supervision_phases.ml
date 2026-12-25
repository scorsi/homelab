open Supervision_tools

type baseline = {
  work : string;
  trace : string;
  events : Reader.event list;
  command : Reader.call list;
  sites : Sites.site list;
}

let names = ["run"; "acquire"; "prepare"; "wait"; "remove"; "wide"; "reopen"]

let mark_of = function "wide" | "reopen" -> "remove" | phase -> phase

let arguments ~phase ~work =
  match phase with
  | "run" -> ["run"; work; "matrix"]
  | "acquire" | "prepare" -> [phase; work]
  | "wait" -> ["wait"; work / "run"]
  | "remove" -> ["remove"; work; "small"]
  | "wide" | "reopen" -> ["remove"; work; phase]
  | _ -> invalid_arg ("Supervision_phases.arguments: " ^ phase)

(* One computation for each key, its failure kept as well as its value. *)
let once table compute key =
  match Hashtbl.find_opt table key with
  | Some (Ok value) -> value
  | Some (Error exception_) -> raise exception_
  | None ->
      let result = try Ok (compute key) with exception_ -> Error exception_ in
      Hashtbl.replace table key result;
      (match result with Ok value -> value | Error exception_ -> raise exception_)

let run_fixture tools (shared, phase) =
  let dir = shared / phase in
  let work = dir / "work" in
  mkdir dir;
  mkdir work;
  let name = "drive" in
  let out = out_of ~dir ~name and trace = trace_of ~dir ~name in
  let drive () = drive tools ~dir ~name [] (arguments ~phase ~work) in
  let subject = ref None in
  let status, events =
    if phase <> "wait" then drive ()
    else begin
      (* A supervisor that has ended and that nobody collected shows every call of the wait. *)
      mkdir (work / "run");
      with_subject ~live:false (fun identity record ->
        subject := Some identity;
        write (work / "run" / "supervision") record;
        drive ())
    end
  in
  equal ~what:"the status of the drive" ~evidence:out "0" (string_of_int status);
  (match phase with
   | "run" ->
       has ~out "class" (Some "pass");
       has ~out "reason" None;
       holds ~what:"a supervision record" ~evidence:(work / "run")
         (read (work / "run" / "supervision") <> "");
       nothing_left work
   | "wait" ->
       has ~out "waited" (Some (work / "run"));
       Unix.unlink (work / "run" / "supervision");
       Unix.rmdir (work / "run")
   | "acquire" -> has ~out "acquired" (Some work)
   | "prepare" -> has ~out "prepared" (Some (work / "run"))
   | _ -> has ~out "removed" (Some (work / "run")));
  if phase <> "run" then
    holds ~what:"no run directory after the drive" ~evidence:work (absent (work / "run"));
  (work, trace, events, !subject)

let fixtures = Hashtbl.create 8
let run tools ~shared phase = once fixtures (run_fixture tools) (shared, phase)
let fixture tools ~shared phase = ignore (run tools ~shared phase)

let site baseline ?call step =
  let wanted (site : Sites.site) =
    site.step = step && (call = None || call = Some site.call) in
  match List.find_opt wanted baseline.sites with
  | Some site -> site
  | None ->
      fail ~expected:("a site of the step " ^ step) ~seen:"none" ~evidence:baseline.trace

let returned_hold baseline ~writes =
  let rank = mark_rank ~trace:baseline.trace baseline.command "run" in
  rule "0" "write" (rank + writes + 1) (Hold "returned")

(* A walk over calls whose order is known up to that of the entries of a directory. *)

type tree =
  | File
  | Directory of (string * tree) list
  | Closed of (string * tree) list

type record = No_file | Refused | Ignored | Named of int

let run_tree =
  Directory
    (["in", Directory ["bin", Directory ["probe", File]]; "out", Directory [];
      "work", Directory []]
     @ List.map (fun name -> (name, File)) ["supervision"; "outcome"; "stdout"; "stderr"])

type walk = {
  file : string;
  path : Reader.call -> string option;
  mutable rest : Reader.call list;
}

let said (call : Reader.call) path =
  Printf.sprintf "%s %s (index %d)" call.name (Option.value ~default:"-" path) call.index

let next walk = match walk.rest with [] -> None | call :: _ -> Some (call, walk.path call)

let take walk name path =
  let expected = Printf.sprintf "%s %s" name (Option.value ~default:"-" path) in
  match next walk with
  | None -> fail ~expected ~seen:"no further call" ~evidence:walk.file
  | Some (call, seen) ->
      if call.name <> name || seen <> path then
        fail ~expected ~seen:(said call seen) ~evidence:walk.file;
      walk.rest <- List.tl walk.rest;
      call

let answer walk (call : Reader.call) expected =
  if call.returned <> Some expected then
    fail ~expected:(Printf.sprintf "another return of the %s at index %d" call.name call.index)
      ~seen:"the one of the trace" ~evidence:walk.file

let argument walk (call : Reader.call) position expected =
  if List.nth_opt call.arguments position <> Some (Number (Int64.of_int expected)) then
    fail
      ~expected:(Printf.sprintf "%d as argument %d of the %s at index %d" expected (position + 1)
                   call.name call.index)
      ~seen:"another" ~evidence:walk.file

(* What an openat2 is asked, from runs.md. A file is opened "to read and without blocking"
   ("Links and replaced entries"), and "every descriptor that the library opens is closed on
   execution" ("In the command"). A directory is opened as one, but one without permission
   "is opened first with O_PATH" ("Removal"). None of them creates anything: the mode is 0. *)
type opening = File_to_read | Directory_to_read | Directory_by_path

let o_nonblock = 0o4000
let o_directory = 0o200000
let o_cloexec = 0o2000000
let o_path = 0o10000000

let flags_of = function
  | File_to_read -> o_nonblock lor o_cloexec
  | Directory_to_read -> o_directory lor o_cloexec
  | Directory_by_path -> o_path lor o_directory lor o_cloexec

let resolve_no_xdev = 0x01
let resolve_no_symlinks = 0x04
let resolve_beneath = 0x08

(* The three that the document names for the statement, the results, the record, the directory
   that prepare opens and those of a removal. *)
let through_nothing = resolve_no_xdev lor resolve_no_symlinks lor resolve_beneath

let asked ~trace (call : Reader.call) opening ~resolution =
  let expected = Printf.sprintf "%d/0/%s" (flags_of opening) in
  let wrong seen =
    fail
      ~expected:(expected (fst resolution) ^ Printf.sprintf " asked of the openat2 at index %d"
                   call.index)
      ~seen ~evidence:trace
  in
  match call.arguments with
  | [_; _; Open_how { flags; mode; resolve }; _] ->
      if not (flags = Int64.of_int (flags_of opening) && mode = 0L
              && snd resolution (Int64.to_int resolve)) then
        wrong (Printf.sprintf "%Ld/%Ld/%Ld" flags mode resolve)
  | _ -> wrong "an argument that the trace does not give"

let exactly bits = (string_of_int bits, ( = ) bits)
let with_bits bits = (Printf.sprintf "(%d and more)" bits, fun seen -> seen land bits = bits)

(* "Until it gives nothing". *)

let rec drain walk name path =
  let call = take walk name path in
  match call.returned with
  | Some (Value 0L) -> ()
  | Some (Value n) when n > 0L -> drain walk name path
  | _ -> answer walk call (Value 0L)

let boot_id = "/proc/sys/kernel/random/boot_id"

let wait_calls walk pid =
  let file path =
    ignore (take walk "openat" (Some path));
    ignore (take walk "read" (Some path));
    ignore (take walk "close" (Some path))
  in
  file boot_id;
  argument walk (take walk "pidfd_open" None) 0 pid;
  file (Printf.sprintf "/proc/%d/stat" pid);
  ignore (take walk "pselect6" None);
  match next walk with
  | Some (({ name = "close"; _ } as call), _) -> ignore (take walk "close" (walk.path call))
  | _ -> ignore (take walk "close" None)

(* The calls that a walk compares: all but those that the runtime makes at any moment and those
   that are of no removal; "lseek" is documented there. *)
let compared tools ~kept calls =
  let skipped = List.filter (fun name -> not (List.mem name kept)) tools.outside in
  List.filter (fun (call : Reader.call) -> not (List.mem call.name skipped)) calls

(* The deepest directories that a removal keeps open, below RUN. *)
let kept_open = 32

let removal tools ~trace calls ~work record tree =
  let first, last = marks ~trace calls "remove" in
  let path = paths calls in
  let within (call : Reader.call) = call.index > first && call.index < last in
  let walk =
    { file = trace; path; rest = compared tools ~kept:["lseek"] (List.filter within calls) } in
  let run = work / "run" in
  let take_ name path = ignore (take walk name (Some path)) in
  let open_ opening path =
    let call = take walk "openat2" (Some path) in
    asked ~trace call opening ~resolution:(exactly through_nothing);
    call
  in
  (* The directories above that the removal closed on its way down. [above] is those above the one
     that is walked, the deepest first. *)
  let evicted = Hashtbl.create 4 in
  let rec directory path children ~closed ~above =
    (* Beyond the bound, one directory above is closed somewhere between the opening of this one
       and the first of its entries. *)
    let depth = List.length above in
    let pending =
      ref (if depth > kept_open then Some (List.nth above (kept_open - 1)) else None) in
    let evict () =
      match !pending, next walk with
      | Some victim, Some ({ name = "close"; _ }, Some seen) when seen = victim ->
          take_ "close" victim;
          Hashtbl.replace evicted victim ();
          pending := None
      | _ -> ()
    in
    if closed then begin
      answer walk (open_ Directory_to_read path) (Failed "EACCES");
      ignore (open_ Directory_by_path path);
      argument walk (take walk "fchmodat" (Some path)) 2 0o700;
      take_ "close" path
    end;
    evict ();
    ignore (open_ Directory_to_read path);
    evict ();
    argument walk (take walk "fchmod" (Some path)) 1 0o700;
    if path = run then supervision ();
    evict ();
    take_ "lseek" path;
    evict ();
    drain walk "getdents64" (Some path);
    evict ();
    if !pending <> None then ignore (take walk "close" !pending);
    let remaining = Hashtbl.create (List.length children) in
    List.iter (fun (name, child) -> Hashtbl.replace remaining (path / name) child) children;
    while Hashtbl.length remaining > 0 do
      match next walk with
      | Some ({ name = "newfstatat"; _ }, Some entry) when Hashtbl.mem remaining entry ->
          take_ "newfstatat" entry;
          let child = Hashtbl.find remaining entry in
          Hashtbl.remove remaining entry;
          (match child with
           | File -> argument walk (take walk "unlinkat" (Some entry)) 2 0
           | Directory children -> directory entry children ~closed:false ~above:(path :: above)
           | Closed children -> directory entry children ~closed:true ~above:(path :: above))
      | seen ->
          fail ~expected:(Printf.sprintf "the look at one of the %d entries left in %s"
                                  (Hashtbl.length remaining) path)
            ~seen:(match seen with None -> "no further call" | Some (call, path) -> said call path)
            ~evidence:trace
    done;
    (* Coming back to a directory that was closed: it is opened again from RUN, before or after
       this one is closed. *)
    let reopen () =
      match above, next walk with
      | parent :: _, Some ({ name = "openat2"; arguments; _ }, _) when Hashtbl.mem evicted parent ->
          ignore (open_ Directory_to_read parent);
          (match arguments with
           | Descriptor (_, Some base) :: Text name :: _
             when base = run && run / name = parent -> ()
           | _ -> fail ~expected:("the way back to " ^ parent ^ " from RUN")
                    ~seen:"another" ~evidence:trace);
          Hashtbl.remove evicted parent
      | _ -> ()
    in
    reopen ();
    take_ "close" path;
    reopen ();
    (match above with
     | parent :: _ when Hashtbl.mem evicted parent ->
         fail ~expected:("the opening again of " ^ parent) ~seen:"none" ~evidence:trace
     | _ -> ());
    argument walk (take walk "unlinkat" (Some path)) 2 0x200
  and supervision () =
    let record_path = run / "supervision" in
    let opened = open_ File_to_read record_path in
    (match opened.arguments with
     | Descriptor (_, Some base) :: Text "supervision" :: _ when base = run -> ()
     | _ -> fail ~expected:"RUN/supervision opened from the descriptor of RUN"
              ~seen:"another opening" ~evidence:trace);
    let bytes () =
      take_ "fstat" record_path;
      drain walk "read" (Some record_path);
      take_ "close" record_path
    in
    match record with
    | No_file -> answer walk opened (Failed "ENOENT")
    | Refused -> answer walk opened (Failed "EACCES")
    | Ignored -> bytes ()
    | Named pid -> bytes (); wait_calls walk pid
  in
  take_ "newfstatat" run;
  (match tree with
   | Directory children -> directory run children ~closed:false ~above:[]
   | File | Closed _ -> invalid_arg "Supervision_phases.removal");
  (* The descriptor of RUN that prepare kept. *)
  let prepared =
    List.find_map (fun (call : Reader.call) ->
      match call.name, call.returned with
      | "openat2", Some (Opened (descriptor, _)) when call.index < first && path call = Some run ->
          Some descriptor
      | _ -> None) calls
  in
  let last_close = take walk "close" (Some run) in
  (match last_close.arguments, prepared with
   | Descriptor (closed, _) :: _, Some kept when closed = kept -> ()
   | _ -> fail ~expected:"the close of the descriptor of RUN that prepare kept"
            ~seen:(said last_close (Some run)) ~evidence:trace);
  match next walk with
  | None -> ()
  | Some (call, path) ->
      fail ~expected:"no further call" ~seen:(said call path) ~evidence:trace

(* What the comparison with a table does not say of a call: what it works on, and its bytes. *)

type look = { trace : string; at : Sites.site -> Reader.call; on : Sites.site -> string option }

let of_step baseline_sites step call =
  List.filter (fun (site : Sites.site) -> site.step = step && site.call = call) baseline_sites

let on look sites step call expected =
  let seen = List.map look.on (of_step sites step call) in
  if seen <> expected then begin
    let text paths = String.concat ", " (List.map (Option.value ~default:"-") paths) in
    fail ~expected:(Printf.sprintf "%s of %s on %s" call step (text expected))
      ~seen:(text seen) ~evidence:look.trace
  end

let bytes_written look site =
  match (look.at site).arguments with
  | Descriptor (_, target) :: Buffer (text, _) :: _ -> (target, text)
  | _ -> fail ~expected:"a write" ~seen:"another call" ~evidence:look.trace

let pipe_write look sites step expected =
  List.iter (fun site ->
    match bytes_written look site with
    | Some target, text when String.starts_with ~prefix:"pipe:" target && text = expected -> ()
    | target, text ->
        fail ~expected:(Printf.sprintf "%S written to a pipe at %s" expected step)
          ~seen:(Printf.sprintf "%S written to %s" text (Option.value ~default:"-" target))
          ~evidence:look.trace) (of_step sites step "write")

let number_argument look sites step call position accepted what =
  List.iter (fun site ->
    match List.nth_opt (look.at site).arguments position with
    | Some (Number n) when accepted (Int64.to_int n) -> ()
    | _ -> fail ~expected:(Printf.sprintf "%s at %s" what (Sites.name site))
             ~seen:"another argument" ~evidence:look.trace) (of_step sites step call)

(* "/a/b" for "/a//c/../b". *)
let normal path =
  let step parts = function
    | "" | "." -> parts
    | ".." -> (match parts with [] -> [] | _ :: parts -> parts)
    | part -> part :: parts
  in
  "/" ^ String.concat "/" (List.rev (List.fold_left step [] (String.split_on_char '/' path)))

let o_creat = 0o100
let o_excl = 0o200

(* Every entry that a process of the drive creates is under RUN. *)
let creations_under_run ~trace ~run events =
  let under path = path = run || String.starts_with ~prefix:(run ^ "/") path in
  let places =
    List.filter_map (function Reader.Process { place; _ } -> Some place | _ -> None) events in
  let creates (call : Reader.call) =
    let flags position =
      match List.nth_opt call.arguments position with
      | Some (Number n) -> Int64.to_int n land o_creat <> 0
      | _ -> false
    in
    match call.name with
    | "mkdir" | "mkdirat" | "creat" | "mknod" | "mknodat" | "symlink" | "symlinkat" | "link"
    | "linkat" | "rename" | "renameat" | "renameat2" | "mount" -> true
    | "open" -> flags 1
    | "openat" -> flags 2
    | _ -> false
  in
  let target (call : Reader.call) =
    match call.name, call.arguments with
    | ("mkdir" | "creat" | "mknod" | "open"), Text path :: _
      when String.starts_with ~prefix:"/" path -> Some (normal path)
    | ("mkdirat" | "mknodat" | "openat"), Descriptor (_, base) :: Text path :: _ ->
        if String.starts_with ~prefix:"/" path then Some (normal path)
        else Option.map (fun base -> normal (base / path)) base
    | _ -> None
  in
  List.iter (fun place ->
    List.iter (fun (call : Reader.call) ->
      if creates call then
        match target call with
        | Some path when under path -> ()
        | path ->
            fail ~expected:"every entry created under RUN"
              ~seen:(Printf.sprintf "%s of %s at %s" (said call path) place trace) ~evidence:trace)
      (Reader.calls events place)) places

let number_of events at =
  List.find_map (function
    | Reader.Process { place; pid } when place = at -> Some pid
    | _ -> None) events
  |> Option.get

let details tools ~work ~trace ~events ~subject ~phase sites =
  let calls = Hashtbl.create 4 in
  let of_place place =
    match Hashtbl.find_opt calls place with
    | Some found -> found
    | None ->
        let all = Reader.calls events place in
        let indexed = Hashtbl.create 512 in
        List.iter (fun (call : Reader.call) -> Hashtbl.replace indexed call.index call) all;
        let found = (indexed, paths all) in
        Hashtbl.replace calls place found;
        found
  in
  let at (site : Sites.site) = Hashtbl.find (fst (of_place site.place)) site.index in
  let look = { trace; at; on = fun site -> snd (of_place site.place) (at site) } in
  let run = work / "run" in
  let on step call expected = on look sites step call expected in
  let asks step opening ~resolution =
    List.iter (fun site -> asked ~trace (at site) opening ~resolution)
      (of_step sites step "openat2")
  in
  let some = List.map Option.some in
  let command = Reader.calls events "0" in
  match phase with
  | "acquire" ->
      let rec prefixes path =
        if path = "/" then [] else prefixes (Filename.dirname path) @ [path] in
      on "1" "readlink" (some (prefixes work));
      on "2" "openat" (some [work]);
      on "3" "flock" (some [work]);
      number_argument look sites "3" "flock" 1 (( = ) 2) "an exclusive lock that is waited for";
      on "4" "fstat" (some [work]);
      on "4" "readlink" (some (prefixes work));
      on "4" "newfstatat" (some [work]);
      on "5" "newfstatat" (some [run])
  | "prepare" ->
      on "1" "mkdirat" (some [run]);
      on "2" "openat2" (some [run]);
      (* "Opens it (openat2, as removal opens a directory)". *)
      asks "2" Directory_to_read ~resolution:(exactly through_nothing);
      on "3" "mkdirat" (some [run / "in"; run / "work"; run / "out"]);
      List.iter (fun step ->
        number_argument look sites step "mkdirat" 2 (( = ) 0o700) "the mode 0700") ["1"; "3"]
  | "wait" ->
      let subject : Host_process.identity = Option.get subject in
      on "2" "openat" (some [boot_id]);
      number_argument look sites "3" "pidfd_open" 0 (( = ) subject.pid) "the supervisor";
      on "4" "openat" (some [Printf.sprintf "/proc/%d/stat" subject.pid])
  | "remove" ->
      removal tools ~trace command ~work Ignored
        (Directory
           ["in", Directory []; "out", Directory []; "supervision", File;
            "work", Directory ["sentinel", File; "closed", Closed ["leaf", File]]])
  | "wide" ->
      removal tools ~trace command ~work No_file
        (Directory
           ["in", Directory []; "out", Directory [];
            "work", Directory
              (("sentinel", File)
               :: List.init 1500 (fun i ->
                 (Printf.sprintf "%04d-%s" (i + 1) (String.make 100 'w'), File)))])
  | "reopen" ->
      let name = String.make 64 'd' in
      let rec nested levels =
        if levels = 0 then ["leaf", File] else [name, Directory (nested (levels - 1))] in
      removal tools ~trace command ~work No_file
        (Directory
           ["in", Directory []; "out", Directory [];
            "work", Directory (("sentinel", File) :: nested 32)])
  | "run" ->
      let files =
        List.map (fun name -> run / name) ["supervision"; "outcome"; "stdout"; "stderr"] in
      let inputs = [run / "in"; run / "in/bin"] in
      on "C1" "openat2" (some inputs);
      on "C1" "newfstatat" (some [run / "in/bin"; run / "in/bin/probe"]);
      on "C2" "openat" (some files);
      number_argument look sites "C2" "openat" 2
        (fun flags -> flags land (o_creat lor o_excl) = o_creat lor o_excl) "a new file";
      number_argument look sites "C2" "openat" 3 (( = ) 0o600) "the mode 0600";
      on "C3" "openat" (some ["/dev/null"]);
      on "C12" "openat" (some [boot_id]);
      List.iter (fun site ->
        if look.on site <> Some (run / "outcome") then
          fail ~expected:"the outcome read from the file of C2" ~seen:(Sites.name site)
            ~evidence:trace) (of_step sites "C13" "pread64");
      let streams = [run / "stdout"; run / "stderr"] in
      List.iter (fun call -> on "C14" call (some streams)) ["fstat"; "newfstatat"; "fchmod"];
      number_argument look sites "C14" "fchmod" 1 (( = ) 0o600) "the mode 0600";
      List.iter (fun call -> on "C15" call (some [run / "out/statement"])) ["openat2"; "fstat"];
      List.iter (fun call -> on "C16" call (some [run / "out/z"])) ["openat2"; "fstat"; "close"];
      on "C17" "close" (some (files @ ["/dev/null"]) @ [None]);
      let maps = List.map (fun name -> "/proc/self" / name) ["setgroups"; "gid_map"; "uid_map"] in
      List.iter (fun call -> on "H4" call (some maps)) ["openat"; "write"; "close"];
      let holder = number_of events "0.1" and supervisor = number_of events "0.1.1" in
      let of_supervisor name = Printf.sprintf "/proc/%d/%s" supervisor name in
      on "H9" "openat" (some [boot_id; of_supervisor "stat"]);
      on "H9" "readlink" (some (List.map of_supervisor ["ns/pid"; "ns/user"; "ns/ipc"]));
      on "H10" "write" [Some (run / "supervision"); None];
      (match List.map (bytes_written look) (of_step sites "H10" "write") with
       | [_, on_disk; Some target, in_pipe]
         when on_disk = in_pipe && String.starts_with ~prefix:"pipe:" target ->
           (match Format_supervision.read on_disk with
            | Record record when record.holder = holder && record.supervisor = supervisor -> ()
            | _ -> fail ~expected:"a record of the holder and the supervisor"
                     ~seen:(Printf.sprintf "%S" on_disk) ~evidence:trace)
       | _ -> fail ~expected:"one record written to RUN/supervision and to the liveness pipe"
                ~seen:"two texts" ~evidence:trace);
      pipe_write look sites "H11" "!";
      on "H14" "write" (some [run / "outcome"]);
      let outcome = "test-outcome 1\nexited 0\n" in
      equal ~what:"the outcome of H14" ~evidence:trace outcome
        (snd (bytes_written look (List.hd (of_step sites "H14" "write"))));
      pipe_write look sites "S3" "!";
      pipe_write look sites "S12" outcome;
      on "X4" "chdir" (some [run / "work"]);
      pipe_write look sites "X6" "x";
      on "X6" "execve" (some ["../in/bin/probe"]);
      creations_under_run ~trace ~run events;
      (* A symbolic link "is never followed" ("Inputs"), and "nothing outside RUN" is read ("Links
         and replaced entries"); of a mount among the inputs the document says nothing. *)
      asks "C1" Directory_to_read 
        ~resolution:(with_bits (resolve_no_symlinks lor resolve_beneath));
      List.iter (fun step -> asks step File_to_read ~resolution:(exactly through_nothing))
        ["C15"; "C16"]
  | _ -> invalid_arg ("Supervision_phases.details: " ^ phase)

(* The calls of a role that the table describes. *)
let span ~trace ~phase ~role calls : Sites.span =
  if role = "command" then
    let first, last = marks ~trace calls (mark_of phase) in
    Between { first = first + 1; last = last - 1 }
  else
    match calls with
    (* What a child does first, whatever it is. *)
    | { name = "set_robust_list"; _ } :: { name = "rt_sigprocmask"; _ }
      :: ({ index = first; _ } : Reader.call) :: _ ->
        let last =
          List.find_map (fun (call : Reader.call) ->
            if role = "program" && call.name = "execve" then Some call.index else None) calls
        in
        Between { first; last = Option.value ~default:max_int last }
    | _ -> fail ~expected:(role ^ " to begin with set_robust_list and rt_sigprocmask")
             ~seen:"other calls" ~evidence:trace

let compare_fixture tools (shared, phase) =
  let work, trace, events, subject = run tools ~shared phase in
  let table = tools.table phase in
  let sites =
    List.concat_map (fun (role, place) ->
      let calls = Reader.calls events place in
      (* The calls that the table names as "outside" are documented, with their number: they are
         compared too, and give the steps that make no other call a place to be killed at. *)
      let named =
        List.filter_map (fun (line : Sites.line) ->
          if line.phase = phase && line.role = role then Some line.call else None) table.lines in
      let outside = List.filter (fun name -> not (List.mem name named)) tools.outside in
      match
        Sites.align table ~outside ~phase ~role ~span:(span ~trace ~phase ~role calls) ~calls
      with
      | Ok sites -> sites
      | Error { expected; seen } -> fail ~expected ~seen ~evidence:trace)
      (Sites.roles table ~phase)
  in
  details tools ~work ~trace ~events ~subject ~phase sites;
  if phase = "run" then reacquire tools ~dir:(shared / phase) work;
  { work; trace; events; command = Reader.calls events "0"; sites }

let baselines = Hashtbl.create 8
let baseline tools ~shared phase = once baselines (compare_fixture tools) (shared, phase)
