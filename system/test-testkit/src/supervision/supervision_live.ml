open Supervision_tools

type t = {
  session : session;
  work : string;
  out : string;
  record : string;
  command : Host_process.identity;
  holder : Host_process.identity;
  supervisor : Host_process.identity;
  program : Host_process.identity;
  listing : string;
}

(* What is of a run, by its record: one line for each process in its process namespace or in its
   user namespace. *)
let members (record : Format_supervision.record) =
  let pid = Printf.sprintf "pid:[%s]" record.pid_namespace in
  let user = Printf.sprintf "user:[%s]" record.user_namespace in
  let ipc = Printf.sprintf "ipc:[%s]" record.ipc_namespace in
  let found =
    Host_namespaces.members [pid; user; ipc]
    |> List.filter (fun (_, names) -> List.mem pid names || List.mem user names)
  in
  let shares names =
    String.concat ","
      (List.filter_map (fun (name, word) -> if List.mem name names then Some word else None)
         [pid, "pid"; user, "user"; ipc, "ipc"])
  in
  List.map (fun ((found : Host_process.t), names) -> (found, shares names)) found

let line ((found : Host_process.t), shares) =
  Printf.sprintf "%d %d parent %d session %d in %s\n" found.identity.pid found.identity.start
    found.parent found.session shares

let text found = String.concat "" (List.map line found)

(* The masks of /proc/PID/status. *)
let mask pid name =
  let file = Printf.sprintf "/proc/%d/status" pid in
  let found =
    String.split_on_char '\n' (read file)
    |> List.find_map (fun line ->
      match String.split_on_char ':' line with
      | [key; value] when key = name ->
          (* The last bit, that of the signal 64, has no place in an [int]. *)
          Some (Int64.to_int (Int64.of_string ("0x" ^ String.trim value)))
      | _ -> None)
  in
  match found with Some mask -> mask | None -> failwith (file ^ ": no " ^ name)

let bit signal = 1 lsl (signal - 1)
let usr1 = bit 10 and usr2 = bit 12 and pipe = bit 13 and term = bit 15

let check_signals ~evidence (command : Host_process.identity) others =
  let has mask bits = mask land bits <> 0 in
  let pid = command.pid in
  holds ~what:"the command with its own mask, ignored signal and handler" ~evidence
    (has (mask pid "SigBlk") usr2 && has (mask pid "SigIgn") usr1 && has (mask pid "SigCgt") term);
  List.iter (fun ((name : string), (identity : Host_process.identity)) ->
    let pid = identity.pid in
    holds ~what:("no signal blocked, SIGPIPE ignored and no handler of the command in " ^ name)
      ~evidence
      (mask pid "SigBlk" = 0 && not (has (mask pid "SigIgn") usr1)
       && has (mask pid "SigIgn") pipe && not (has (mask pid "SigCgt") term))) others

(* "PID START", as the fixture's program and its child wrote it of themselves. *)
let identity_in path =
  match String.split_on_char ' ' (String.trim (read path)) with
  | [pid; start] -> ({ pid = int_of_string pid; start = int_of_string start }
                     : Host_process.identity)
  | _ -> failwith (path ^ ": not an identity")

let record_of path =
  match Format_supervision.read (read path) with
  | Record record -> record
  | _ -> fail ~expected:"a supervision record of a run that lives" ~seen:"none"
           ~evidence:path

let appears session paths =
  let whole path = (not (absent path)) && String.ends_with ~suffix:"\n" (read path) in
  match
    Host_clock.look ~every_ms:5 ~until:(in_ms 30_000) (fun () ->
      if List.for_all whole paths then Some () else None)
  with
  | Some _ -> ()
  | None ->
      fail ~expected:"the program and its child to live within 30 seconds" ~seen:"no word"
        ~evidence:(trace session)

let describe session work =
  let run = work / "run" in
  ignore (blocked session "0" "wait4");
  let program_file = run / "work" / "program" and child_file = run / "work" / "child" in
  appears session [program_file; child_file];
  let path = run / "supervision" in
  let evidence = trace session in
  let bytes = read path in
  let record = record_of path in
  let found = members record in
  let member what pid =
    match List.find_opt (fun ((found : Host_process.t), _) -> found.identity.pid = pid) found with
    | Some member -> member
    | None ->
        fail ~expected:(what ^ " in the listing") ~seen:(text found) ~evidence
  in
  let check what ((found : Host_process.t), shares) ~parent ~shared ~identity =
    equal ~what:("the namespaces shared by " ^ what) ~evidence shared shares;
    equal ~what:("the parent of " ^ what) ~evidence (string_of_int parent)
      (string_of_int found.parent);
    Option.iter (fun (identity : Host_process.identity) ->
      equal ~what:("the start time of " ^ what) ~evidence (string_of_int identity.start)
        (string_of_int found.identity.start)) identity
  in
  let command =
    match Host_process.read (pid session "0") with
    | Some found -> found.identity
    | None -> failwith "the command has ended"
  in
  let program = identity_in program_file and child = identity_in child_file in
  let holder = member "the holder" record.holder in
  let supervisor = member "the supervisor" record.supervisor in
  let all = "pid,user,ipc" in
  let named : Host_process.identity =
    { pid = record.supervisor; start = int_of_string record.start } in
  check "the holder" holder ~parent:command.pid ~shared:"user,ipc" ~identity:None;
  check "the supervisor" supervisor ~parent:record.holder ~shared:all ~identity:(Some named);
  check "the program" (member "the program" program.pid) ~parent:record.supervisor ~shared:all
    ~identity:(Some program);
  let detached = member "the detached child" child.pid in
  check "the detached child" detached ~parent:program.pid ~shared:all ~identity:(Some child);
  equal ~what:"the session of the detached child" ~evidence (string_of_int child.pid)
    (string_of_int (fst detached).session);
  equal ~what:"the count of the processes listed" ~evidence "4"
    (string_of_int (List.length found));
  let holder = (fst holder).identity in
  check_signals ~evidence command ["the holder", holder; "the supervisor", named];
  holds ~what:"a handler of the command that did not run" ~evidence (absent (work / "handler"));
  no_mounts work;
  { session; work; out = out session; record = bytes; command; holder; supervisor = named;
    program; listing = text found }

let with_run tools ~dir ~kind ?(rules = []) f =
  let work = dir / "work" in
  traced tools ~dir ~name:"owner" rules ["run"; work; kind] (fun session ->
    f (describe session work))

let list_again live =
  match Format_supervision.read live.record with
  | Record record -> text (members record)
  | _ -> assert false

let finish ?work live =
  let work = Option.value ~default:live.work work in
  write (work / "run" / "work" / "finish") ""

let ended_with live status class_ =
  equal ~what:"the status of the command" ~evidence:live.out (string_of_int status)
    (string_of_int (join live.session));
  has ~out:live.out "class" class_

let signal identity number =
  match Host_process.signal identity number with
  | Sent -> ()
  | Ended | Another _ -> failwith "a process of the run had ended before it was signalled"
