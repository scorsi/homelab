open Runner_test_support
module B = Sexp_budget
module E = Sexp_eval
module V = Sexp_value
module R = Test_report
module F = Fake_backend
module Backend = Test_backend

let budget ?(now = Sys.time) ?(memory = 256_000_000.) () =
  B.start ~now ~time_ms:60_000. ~memory_bytes:memory ~max_depth:1000
let show v = Sexp_printer.to_string (budget ()) v
let integer n = V.Number (Sexp_number.of_int n)
let string s = V.String s
let data source =
  match Sexp_reader.all (budget ()) Sexp_reader.Data ~source:"native-test data" source with
  | [_, value] -> value
  | _ -> failwith "expected one data form"

let operations =
  [ "start", 3; "end", 2; "run", 3; "read-file", 3; "read-bytes", 3; "directory", 2;
    "log", 2; "begin-step", 2; "end-step", 3; "now", 1; "sleep", 2 ]

let host limits body =
  let source = "native-test.sexp" in
  let find = function
    | "probe.native" -> Ok { E.source; bytes =
        "(ns probe.native {:sexp-lang/core false} (:require [test.native :as n]))\n" ^ body;
        exports = V.Map.empty }
    | name -> Error ("unexpected namespace " ^ name)
  in
  let host =
    { E.resolver = { find; visible = (fun ~requirer:_ ~required:_ -> Ok ()) };
      interfaces = [Sexp_kernel.interface; Test_native.interface] }
  in
  E.create limits ~namespace:"probe.host" host

let binding name = "(def use-" ^ name ^ " n/" ^ name ^ ")\n"
let using = String.concat "" (List.map (fun (name, _) -> binding name) operations)

type world = {
  eval : E.t; session : Test_native.session; calls : unit -> F.call list;
  events : unit -> R.event list; report : string; stdout : string; stderr : string;
  environment : V.t; log : V.t; clock : V.t; contents : string; started_at : float;
}

let with_fd path use =
  let fd = Unix.openfile path [Unix.O_CREAT; Unix.O_EXCL; Unix.O_RDWR; Unix.O_APPEND] 0o600 in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> use fd)

let elapsed_ms started_at = int_of_float ((now () -. started_at) *. 1000.)

let world ?(script = F.script) ?(soft = 5000) ?(grace = 1000)
    ?(processor = Sys.time) ?memory ?(body = "") ?(sample_clock = fun sample -> sample ()) f =
  temporary "native" (fun root ->
    let contents = root / "contents" in
    let directory = root / "backend" in
    let staging = root / "staging" in
    List.iter mkdir [contents; directory; staging];
    let backend, calls = F.create script in
    let opened = ok (backend.open_
      { run = root; directory; contents = (function "box" -> Some contents | _ -> None); hidden = [] }) in
    let limits = budget ~now:processor ?memory () in
    let eval = host limits (using ^ body) in
    (match E.load eval "probe.native" with
     | E.Value _ -> ()
     | _ -> failwith "cannot load test.native bindings");
    let report = root / "report" and stdout = root / "stdout" and stderr = root / "stderr" in
    with_fd report (fun report_fd ->
      with_fd stdout (fun out ->
        with_fd stderr (fun err ->
          let started_at = now () in
          let clock () = sample_clock (fun () -> elapsed_ms started_at) in
          (* Fixed timestamps for the byte-for-byte report fixture only. *)
          let writer = R.create report_fd ~now:(fun () -> 250) in
          let session = Test_native.session ~budget:limits ~opened ~report:writer ~now:clock
            ~soft_deadline_ms:soft ~grace_ms:grace ~staging ~streams:(fun _ -> out, err) in
          let events () = fst (ok (R.read (read report))) |> List.map snd in
          f { eval; session; calls; events; report; stdout; stderr; contents; started_at;
              environment = Test_native.environment session "box";
              log = Test_native.log session; clock = Test_native.clock session }))))

let native w name =
  match E.definition w.eval ~namespace:"probe.native" ("use-" ^ name) with
  | Some { value = Some v; _ } -> v
  | _ -> failwith ("native not bound: " ^ name)

let call w name args = E.apply w.eval (native w name) args
let timeout = integer 1000
let empty = data "{}"
let start w = call w "start" [w.environment; empty; timeout]
let command = data {|{:arguments ["/program" "" "two words" "line\nbreak" "-x"] :directory "below" :environment {"Z" "last" "a" "lower"} :input "input\n"}|}
let simple_command = data {|{:arguments ["program"] :directory "." :environment {} :input nil}|}

let error ?(details = "{}") category message f =
  match f () with
  | exception E.Raised e ->
    text category (show (V.Keyword e.category));
    text message e.message;
    text details (show (V.Map (e.data, V.no_annotation)))
  | result -> failwith ("expected " ^ category ^ ", got " ^ show result)

let no_effect w f =
  let events = w.events () and calls = List.length (w.calls ()) in
  f ();
  check "a refusal wrote an event" (w.events () = events);
  check "a refusal reached the backend" (List.length (w.calls ()) = calls)

let arguments w started =
  [ "start", [w.environment; empty; timeout], "an environment";
    "end", [started; timeout], "a started environment";
    "run", [started; command; timeout], "a started environment";
    "read-file", [started; string "f"; timeout], "a started environment";
    "read-bytes", [started; string "f"; timeout], "a started environment";
    "directory", [started; string "."], "a started environment";
    "log", [w.log; string "s"], "the log";
    "begin-step", [w.log; string "s"], "the log";
    "end-step", [w.log; string "s"; data ":returned"], "the log";
    "now", [w.clock], "the clock";
    "sleep", [w.clock; integer 1], "the clock" ]

let argument_checks () =
  test "all natives: exact arity, capability kind and validation before side effects" (fun () ->
    world (fun w ->
      let started = start w in
      let natives = Test_native.interface.E.natives in
      text "test.native" Test_native.interface.namespace;
      check "wrong interface size" (List.length natives = 11);
      List.iter (fun (name, arity) ->
        let definition = List.find (fun (n : E.native_definition) -> n.name = name) natives in
        check ("wrong arity for " ^ name) (definition.arities = [E.Exactly arity])) operations;
      List.iter (fun (name, arguments, expected_kind) ->
        let arity = List.length arguments in
        no_effect w (fun () ->
          List.iter (fun count -> error ":arity"
            (Printf.sprintf "wrong number of arguments (%d) passed to %s" count name)
            (fun () -> call w name (List.init count (fun _ -> V.Nil))))
            (List.filter ((<>) arity) (List.init (arity + 3) Fun.id));
          error ":type" (name ^ ": argument 1: expected " ^ expected_kind ^ ", got nil")
            (fun () -> call w name (V.Nil :: List.tl arguments));
          let other, printed =
            match name with
            | "log" | "begin-step" | "end-step" -> w.clock, "#<capability clock>"
            | _ -> w.log, "#<capability log>"
          in
          error ":type" (name ^ ": argument 1: expected " ^ expected_kind ^ ", got " ^ printed)
            (fun () -> call w name (other :: List.tl arguments)))) (arguments w started);
      let cases =
        [ "start", [w.environment; V.Nil; string ""], "argument 2: expected a map, got nil";
          "start", [w.environment; empty; string ""], "argument 3: expected an integer, got string";
          "end", [started; Sexp_value.Number (Sexp_number.double 1.)], "argument 2: expected an integer, got double";
          "run", [started; V.Nil; timeout], "argument 2: expected a map, got nil";
          "run", [started; empty; data "1/2"], "argument 3: expected an integer, got ratio";
          "directory", [started; V.Nil], "argument 2: expected a string, got nil";
          "log", [w.log; V.Nil], "argument 2: expected a string, got nil";
          "begin-step", [w.log; V.Nil], "argument 2: expected a string, got nil";
          "end-step", [w.log; V.Nil; V.Nil], "argument 2: expected a string, got nil";
          "end-step", [w.log; string ""; V.Nil], "argument 3: expected a keyword, got nil";
          "sleep", [w.clock; V.Nil], "argument 2: expected an integer, got nil" ]
        @ List.concat_map (fun name ->
          [name, [started; V.Nil; timeout], "argument 2: expected a string, got nil";
           name, [started; string "/"; V.Nil], "argument 3: expected an integer, got nil"])
          ["read-file"; "read-bytes"]
      in
      List.iter (fun (name, args, suffix) ->
        no_effect w (fun () -> error ":type" (name ^ ": " ^ suffix) (fun () -> call w name args))) cases;
      List.iter (fun (name, args, _) ->
        List.iter (fun (bad, expected) ->
          let args = List.rev (integer bad :: List.tl (List.rev args)) in
          no_effect w (fun () -> error ":test/invalid" (name ^ expected) (fun () -> call w name args)))
          (match name with
           | "sleep" -> [0, ": the duration is 0 ms, not from 1 to 86400000";
                          86_400_001, ": the duration is 86400001 ms, not from 1 to 86400000"]
           | _ -> [0, ": the timeout is 0 ms, not from 1 to 86400000";
                   86_400_001, ": the timeout is 86400001 ms, not from 1 to 86400000"]))
        (List.filter (fun (name, _, _) -> List.mem name
          ["start"; "end"; "run"; "read-file"; "read-bytes"; "sleep"]) (arguments w started))));
  test "loading with a made-up capability raises a type error" (fun () ->
    let eval = host (budget ()) "(n/log \"#<capability log>\" \"must not be written\")\n" in
    match E.load eval "probe.native" with
    | E.Error e ->
      text ":type" (show (V.Keyword e.category));
      text "log: argument 1: expected the log, got string" e.message
    | _ -> failwith "loading unexpectedly accepted a made-up capability")

let with_directory path value =
  V.Map (V.Map.add (budget ()) (string path) value V.Map.empty, V.no_annotation)

let value_checks () =
  test "path, directory map, command and step value refusals" (fun () ->
    world (fun w ->
      let e = start w in
      let d = call w "directory" [e; string "."] in
      let reject category name message args =
        no_effect w (fun () -> error category (name ^ ": " ^ message) (fun () -> call w name args))
      in
      let invalid = reject ":test/invalid" in
      List.iter (fun name ->
        invalid name "\"/escape\" is not an environment path" [e; string "/escape"; timeout];
        invalid name "\".\" is not a file" [e; string "."; timeout]) ["read-file"; "read-bytes"];
      invalid "directory" "\"../escape\" is not an environment path" [e; string "../escape"];
      List.iter (fun (directories, message) -> invalid "start" message [w.environment; directories; timeout])
        [ data "{:path nil}", "directories: expected a map from paths to directories";
          data "{\"path\" nil}", "directories: expected a map from paths to directories";
          with_directory "." d, "\".\" is the root of the environment";
          with_directory "a//b" d, "\"a//b\" is not an environment path";
          V.Map (V.Map.add (budget ()) (string "a/b") d
            (V.Map.add (budget ()) (string "a") d V.Map.empty), V.no_annotation),
          "\"a/b\" lies inside \"a\"" ];
      invalid "start" "\".\" is the root of the environment"
        [w.environment; with_directory "." d; integer 0];
      let fields arguments directory environment input =
        data (Printf.sprintf "{:arguments %s :directory %s :environment %s :input %s}"
          arguments directory environment input)
      in
      List.iter (fun (command, message) -> invalid "run" message [e; command; timeout])
        [ empty, "command: expected exactly :arguments, :directory, :environment and :input";
          data {|{:arguments ["p"] :directory "." :environment {} :input nil :extra nil}|},
          "command: expected exactly :arguments, :directory, :environment and :input";
          fields "() " {| "." |} "{}" "nil", ":arguments: expected a vector of strings";
          fields "[1]" {| "." |} "{}" "nil", ":arguments: expected a vector of strings";
          fields {|["p"]|} "nil" "{}" "nil", ":directory: expected a string";
          fields {|["p"]|} {| "." |} {|{"K" 1}|} "nil", ":environment: expected a map from strings to strings";
          fields {|["p"]|} {| "." |} {|{:K "v"}|} "nil", ":environment: expected a map from strings to strings";
          fields {|["p"]|} {| "." |} "{}" "1", ":input: expected a string or nil";
          fields "[]" {| "." |} "{}" "nil", ":arguments is empty";
          fields {|["p"]|} {| "." |} {|{"=" "v" "" "v"}|} "nil", "\"\" is not the name of an environment variable";
          fields {|["p"]|} {| "." |} {|{"A=B" "v"}|} "nil", "\"A=B\" is not the name of an environment variable";
          fields {|["p"]|} {| "/absolute" |} "{}" "nil", "\"/absolute\" is not an environment path";
          fields {|["p" "\u0000"]|} {| "." |} "{}" {|"a\u0000"|}, ":arguments holds a NUL character";
          fields {|["p"]|} {| "x\u0000" |} "{}" "nil", ":directory holds a NUL character";
          fields {|["p"]|} {| "." |} {|{"A\u0000" "v"}|} "nil", ":environment holds a NUL character";
          fields {|["p"]|} {| "." |} {|{"A" "\u0000"}|} "nil", ":environment holds a NUL character";
          fields {|["p"]|} {| "." |} "{}" {|"a\u0000"|}, ":input holds a NUL character";
          fields {|["p"]|} {| "." |} "{}" ("\"" ^ String.make 1_048_577 'x' ^ "\""),
          ":input has 1048577 bytes, more than 1048576" ];
      invalid "begin-step" "the name of a step has 1 to 255 bytes" [w.log; string ""];
      invalid "end-step" "the name of a step has 1 to 255 bytes" [w.log; string (String.make 256 'n'); data ":returned"];
      invalid "end-step" "expected :returned or :raised" [w.log; string "s"; data ":other"];
      reject ":test/step" "end-step" "no step is in progress" [w.log; string "s"; data ":returned"];
      text "nil" (show (call w "begin-step" [w.log; string "outer"]));
      text "nil" (show (call w "begin-step" [w.log; string "inner"]));
      reject ":test/step" "end-step" "\"outer\" is not the step in progress, which is \"inner\""
        [w.log; string "outer"; data ":returned"];
      text "nil" (show (call w "end-step" [w.log; string "inner"; data ":raised"]));
      text "nil" (show (call w "end-step" [w.log; string "outer"; data ":returned"]));
      check "nested step report"
        (w.events () = [R.Operation (1, Start {environment="box"}); Done (1, Started {start=1});
                         Step_begin "outer"; Step_begin "inner";
                         Step_end ("inner", Raised); Step_end ("outer", Returned)])))

let results () =
  test "operations, arguments, numbered events, stream ranges and byte-for-byte report" (fun () ->
    let run = function
      | F.Run { command = { input = "input\n"; _ }; _ } ->
        F.reply ~stdout:"one\n" ~stderr:"err" (Ok (Backend.Exited 7))
      | F.Run _ ->
        F.reply ~stdout:"\255" ~stderr:(String.make 1_048_577 'x') (Ok (Backend.Signaled 9))
      | _ -> assert false
    in
    world ~script:{F.script with run} (fun w ->
      write (w.contents / "f") "hé";
      let e = start w in
      text "#<capability environment box>" (show w.environment);
      text "#<capability started box#1>" (show e);
      text "#<capability directory box#1:.>" (show (call w "directory" [e; string "."]));
      text "#<capability log>" (show w.log);
      text "#<capability clock>" (show w.clock);
      let before = elapsed_ms w.started_at in
      let observed = int_of_string (show (call w "now" [w.clock])) in
      check "now is outside the elapsed clock samples"
        (before <= observed && observed <= elapsed_ms w.started_at);
      text {|{:exit 7 :signal nil :stderr "err" :stderr-bytes 3 :stdout "one\n" :stdout-bytes 4}|}
        (show (call w "run" [e; command; timeout]));
      text {|{:exit nil :signal 9 :stderr nil :stderr-bytes 1048577 :stdout nil :stdout-bytes 1}|}
        (show (call w "run" [e; simple_command; timeout]));
      text "\"hé\"" (show (call w "read-file" [e; string "f"; timeout]));
      text "\"68c3a9\"" (show (call w "read-bytes" [e; string "f"; timeout]));
      text "nil" (show (call w "log" [w.log; string "one\nline"]));
      let before = now () in
      text "nil" (show (call w "sleep" [w.clock; integer 20]));
      check "sleep returned before 20 ms" (now () >= before +. 0.020);
      check "the clock did not advance across sleep"
        (int_of_string (show (call w "now" [w.clock])) > observed);
      text "nil" (show (call w "end" [e; timeout]));
      text "one\n\255" (read w.stdout);
      text ("err" ^ String.make 1_048_577 'x') (read w.stderr);
      text {|test-report 1
250 operation 1 start "box"
250 done 1 started 1
250 operation 2 run "box" 1 "[\"/program\" \"\" \"two words\" \"line\\nbreak\" \"-x\"]"
250 done 2 exited 7 0 4 0 3
250 operation 3 run "box" 1 "[\"program\"]"
250 done 3 signaled 9 4 1 3 1048577
250 operation 4 read-file "box" 1 "f"
250 done 4 ok 3
250 operation 5 read-bytes "box" 1 "f"
250 done 5 ok 3
250 log "one\nline"
250 operation 6 sleep 20
250 done 6 ok
250 operation 7 end "box" 1
250 done 7 ok
|} (read w.report);
      match w.calls () with
      | [ Open _; Start {name="box"; directories=[]; root; _};
          Run {command; root=first; _}; Run {command=second; root=other; _};
          Read {path="f"; max=1_048_576; root=third; _};
          Read {path="f"; max=1_048_576; root=fourth; _}; Stop {root=last; _} ] ->
        check "commands or file operations reached another start"
          (List.for_all ((=) root) [first; other; third; fourth; last]);
        check "converted command"
          (command = {Backend.arguments=["/program"; ""; "two words"; "line\nbreak"; "-x"];
                      directory="below"; environment=["Z","last"; "a","lower"]; input="input\n"});
        check "nil input and explicit empty environment"
          (second = {Backend.arguments=["program"]; directory="."; environment=[]; input=""});
        check "fake stop altered the stored contents" (read (root / "f") = "hé")
      | _ -> failwith "wrong backend calls"));
  test "exact read and log size bounds and non-text file handling" (fun () ->
    world (fun w ->
      write (w.contents / "binary") "\000\255";
      write (w.contents / "large") (String.make 1_048_577 'a');
      write (w.contents / "bound") (String.make 1_048_576 'b');
      Unix.symlink "bound" (w.contents / "link");
      mkdir (w.contents / "dir");
      Unix.symlink "dir" (w.contents / "linkdir");
      let e = start w in
      let read name path () = call w name [e; string path; timeout] in
      text "\"00ff\"" (show (read "read-bytes" "binary" ()));
      text (String.make 1_048_576 'b')
        (match read "read-file" "bound" () with V.String s -> s | _ -> failwith "expected a string");
      (match read "read-bytes" "bound" () with
       | V.String s ->
         check "read-bytes returned the wrong length at the raw-byte bound" (String.length s = 2_097_152);
         for i = 0 to 1_048_575 do
           check "incorrect hex at the raw-byte bound" (s.[2*i] = '6' && s.[2*i+1] = '2')
         done
       | _ -> failwith "expected a hexadecimal string");
      error ":test/not-text" "read-file: \"binary\" is not valid UTF-8" (read "read-file" "binary");
      check "a non-text read did not end with a report error"
        (List.take 2 (List.rev (w.events ())) = [
          R.Done (5, Error {category=":test/not-text"; message="read-file: \"binary\" is not valid UTF-8"});
          Operation (5, Read_file {environment="box"; start=1; path="binary"})]);
      List.iter (fun name ->
        error ":test/no-file" (name ^ ": \"absent\" does not exist") (read name "absent");
        List.iter (fun path -> error ":test/not-a-file" (name ^ ": \"" ^ path ^ "\" is not a regular file")
          (read name path)) ["dir"; "link"; "linkdir/file"];
        error ~details:"{:bytes 1048577}" ":test/too-large"
          (name ^ ": \"large\" has 1048577 bytes, more than 1048576") (read name "large"))
        ["read-file"; "read-bytes"];
      ignore (call w "log" [w.log; string (String.make 4096 'x')]);
      ignore (call w "log" [w.log; string (String.make 4092 'x' ^ "éabc")]);
      check "log cut in a UTF-8 character"
        (List.take 2 (List.rev (w.events ())) =
          [R.Log (String.make 4092 'x' ^ "…"); R.Log (String.make 4096 'x')])));
  test "run accepts exactly 1048576 input and stream bytes" (fun () ->
    let bytes = String.make 1_048_576 'b' in
    let run = function
      | F.Run {command; _} ->
        text bytes command.input;
        F.reply ~stdout:bytes (Ok (Backend.Exited 255))
      | _ -> assert false
    in
    world ~script:{F.script with run} (fun w ->
      let cmd = data ("{:arguments [\"relative\"] :directory \".\" :environment {} :input \"" ^ bytes ^ "\"}") in
      let e = start w in
      text ("{:exit 255 :signal nil :stderr \"\" :stderr-bytes 0 :stdout \"" ^ bytes ^ "\" :stdout-bytes 1048576}")
        (show (call w "run" [e; cmd; timeout]));
      text bytes (read w.stdout)))

let failures_and_time () =
  test "directory exports pass a copied snapshot to the destination start" (fun () ->
    world (fun w ->
      mkdir (w.contents / "folder");
      write (w.contents / "folder/tool") "executable";
      Unix.chmod (w.contents / "folder/tool") 0o700;
      Unix.symlink "tool" (w.contents / "folder/link");
      let first = start w in
      let directory = call w "directory" [first; string "folder"] in
      text "#<capability directory box#1:folder>" (show directory);
      let destination = Test_native.environment w.session "other" in
      let second = call w "start" [destination; with_directory "at/place" directory; timeout] in
      text "#<capability started other#2>" (show second);
      match w.calls () with
      | [ Open _; Start {root; _}; Export {root=from; path="folder"; into; until=export_until};
          Start {name="other"; root=to_; directories=["at/place", staged]; until=start_until} ] ->
        check "start used the wrong export" (root = from && into = staged);
        check "start and export did not share the operation timeout" (export_until = start_until);
        let placed = to_ / "at/place" in
        text "executable" (read (placed / "tool"));
        check "execute bit missing" ((Unix.stat (placed / "tool")).Unix.st_perm land 0o100 <> 0);
        text "tool" (Unix.readlink (placed / "link"));
        write (root / "folder/tool") "later";
        text "executable" (read (placed / "tool"))
      | _ -> failwith "wrong export or start calls"));
  test "backend refusals, expiration and revocation" (fun () ->
    let run = function
      | F.Run {command = {arguments=["program"]; _}; _} ->
        F.reply (Error (Backend.Refused (Not_started "scripted refusal")))
      | F.Run {until; _} -> wait_until until; F.reply (Error Backend.Expired)
      | _ -> assert false
    in
    let stop call _ = match call with
      | F.Stop {until; _} -> wait_until until; Error Backend.Expired
      | _ -> assert false
    in
    world ~script:{F.script with run; stop} (fun w ->
      write (w.contents / "occupied") "fixture";
      let e = start w in
      let directory path = call w "directory" [e; string path] in
      let pass target source () =
        call w "start" [w.environment; with_directory target (directory source); timeout]
      in
      error ":test/exists" "start: \"occupied\" is in the contents of the environment" (pass "occupied" ".");
      error ":test/no-directory" "start: missing of box#1 is not a directory" (pass "new" "missing");
      let root = match w.calls () with
        | Open _ :: Start {root; _} :: _ -> root
        | _ -> failwith "no started environment"
      in
      mkdir (root / "fifo");
      Unix.mkfifo (root / "fifo/pipe") 0o600;
      error ":test/not-copied" "start: fifo of box#1 holds \"pipe\", which is neither a file, a directory nor a symbolic link"
        (pass "new" "fifo");
      error ~details:{|{:program "program"}|} ":test/not-started" "run: \"program\": scripted refusal"
        (fun () -> call w "run" [e; simple_command; timeout]);
      error ~details:{|{:operation "run" :timeout-ms 1000}|} ":test/timeout" "run: not done after 1000 ms"
        (fun () -> call w "run" [e; command; timeout]);
      let d = directory "." in
      error ~details:{|{:operation "end" :timeout-ms 1000}|} ":test/timeout" "end: not done after 1000 ms"
        (fun () -> call w "end" [e; timeout]);
      no_effect w (fun () ->
        error ":capability" "capability started box#1 is revoked" (fun () -> call w "directory" [e; string "."]);
        error ":capability" "capability directory box#1:. is revoked"
          (fun () -> call w "start" [w.environment; with_directory "copy" d; timeout]))));
  test "expired start and reads write consecutive operation/done pairs" (fun () ->
    let expires = ref true in
    let start call proceed = match call with
      | F.Start {until; _} when !expires -> wait_until until; Error Backend.Expired
      | _ -> proceed ()
    in
    let read call _ = match call with
      | F.Read {until; _} -> wait_until until; Error Backend.Expired
      | _ -> assert false
    in
    world ~script:{F.script with start; read} (fun w ->
      let time = integer 50 in
      error ~details:{|{:operation "start" :timeout-ms 50}|} ":test/timeout" "start: not done after 50 ms"
        (fun () -> call w "start" [w.environment; empty; time]);
      expires := false;
      let e = call w "start" [w.environment; empty; timeout] in
      List.iter (fun (name, message, details) -> error ~details ":test/timeout" message
        (fun () -> call w name [e; string "f"; time]))
        ["read-file", "read-file: not done after 50 ms", {|{:operation "read-file" :timeout-ms 50}|};
         "read-bytes", "read-bytes: not done after 50 ms", {|{:operation "read-bytes" :timeout-ms 50}|}];
      match w.events () with
      | [
          R.Operation (1, Start {environment="box"});
          Done (1, Error {category=":test/timeout"; message="start: not done after 50 ms"});
          Operation (2, Start {environment="box"}); Done (2, Started {start=1});
          Operation (3, Read_file {environment="box"; start=1; path="f"});
          Done (3, Error {category=":test/timeout"; message="read-file: not done after 50 ms"});
          Operation (4, Read_bytes {environment="box"; start=1; path="f"});
          Done (4, Error {category=":test/timeout"; message="read-bytes: not done after 50 ms"})] -> ()
      | _ -> failwith ("wrong expiration report:\n" ^ Runner_test_support.read w.report)));
  test "session end revokes every capability kind" (fun () ->
    world (fun w ->
      let fresh = start w in
      let dir = call w "directory" [fresh; string "."] in
      Test_native.revoke_all w.session;
      List.iter (fun (name, args, _) ->
        let capability = match name with
          | "start" -> "environment box"
          | "log" | "begin-step" | "end-step" -> "log"
          | "sleep" | "now" -> "clock"
          | _ -> "started box#1"
        in
        let other, other_name =
          match capability with
          | "log" -> w.clock, "clock"
          | _ -> w.log, "log"
        in
        no_effect w (fun () ->
          error ":capability" ("capability " ^ capability ^ " is revoked")
            (fun () -> call w name args);
          error ":capability" ("capability " ^ other_name ^ " is revoked")
            (fun () -> call w name (other :: List.tl args)))) (arguments w fresh);
      (* Use a live destination capability so its earlier validation cannot hide the
         revoked directory. *)
      let destination = Test_native.environment w.session "other" in
      no_effect w (fun () -> error ":capability" "capability directory box#1:. is revoked"
        (fun () -> call w "start" [destination; with_directory "copy" dir; timeout]))));
  test "backend until: requested duration or remaining time, never past soft deadline" (fun () ->
    world (fun w ->
      write (w.contents / "f") "text";
      let before = now () in
      let e = start w in
      let after = now () in
      (match w.calls () with
       | [Open _; Start {until; _}] ->
         check "start did not receive its requested 1000 ms"
           (until >= before +. 0.999 && until <= after +. 1.001)
       | _ -> failwith "expected exactly one backend start");
      let before = now () in
      ignore (call w "read-file" [e; string "f"; integer 86_400_000]);
      let spent = now () -. before in
      let soft = w.started_at +. 5. in
      (match List.rev (w.calls ()) with
       | Read {until; _} :: _ ->
         (* Account for integer clock rounding and any scheduling between
            sampling the absolute and elapsed clocks within this call. *)
         check "read did not receive the remaining time before the deadline"
           (abs_float (until -. soft) <= spent +. 0.001)
       | _ -> failwith "missing backend read");
      Test_native.soft_deadline w.session;
      Test_native.soft_deadline w.session;
      check "session did not record soft deadline" (Test_native.soft_deadline_came w.session);
      check "soft deadline duplicated or absent"
        (List.filter ((=) R.Soft_deadline) (w.events ()) = [R.Soft_deadline])));
  test "loss is uncatchable and reported after done lost" (fun () ->
    let run _ = F.reply (Error (Backend.Lost "scripted loss")) in
    world ~script:{F.script with run} (fun w ->
      let e = start w in
      (match call w "run" [e; simple_command; timeout] with
       | exception Test_native.Lost {environment="box"; start=1; diagnostic="scripted loss"} -> ()
       | _ -> failwith "expected native loss");
      check "loss report"
        (w.events () = [R.Operation (1, Start {environment="box"}); Done (1, Started {start=1});
          Operation (2, Run {environment="box"; start=1; arguments={|["program"]|}});
      Done (2, Lost); Lost_event {environment="box"; start=1; diagnostic="scripted loss"}])))

let operation_boundaries () =
  test "a memory limit in the read-bytes result writes no done" (fun () ->
    let exercise ?memory inspect =
      world ?memory (fun w ->
        write (w.contents / "full") (String.make 1_048_576 'a');
        let e = start w in
        let prefix = [
          R.Operation (1, Start {environment="box"}); Done (1, Started {start=1});
          Operation (2, Read_bytes {environment="box"; start=1; path="full"})] in
        let read () = call w "read-bytes" [e; string "full"; timeout] in
        inspect w prefix read)
    in
    exercise (fun w prefix read ->
      check "control did not produce the full hexadecimal result"
        (match read () with V.String bytes -> String.length bytes = 2_097_152 | _ -> false);
      check "wrong control report" (w.events () = prefix @ [Done (2, Read {bytes=1_048_576})]));
    exercise ~memory:2_800_000. (fun w prefix read ->
      (match read () with
       | exception B.Exhausted B.Memory -> ()
       | _ -> failwith "read-bytes did not exhaust the memory limit");
      check "read-bytes wrote done despite exhausting memory in its result" (w.events () = prefix)));
  test "a delayed clock sample does not extend the backend soft deadline" (fun () ->
    let delay_next = ref false and delayed = ref false in
    let sample_clock sample =
      let value = sample () in
      if !delay_next then (
        delay_next := false;
        (* Pause across the 500 ms soft deadline after sampling, before
           handing the timestamp to the session. *)
        wait_until (now () +. 0.800);
        delayed := true);
      value
    in
    world ~soft:500 ~sample_clock (fun w ->
      write (w.contents / "sample") "bytes";
      let e = start w in
      let soft = w.started_at +. 0.500 in
      check "fixture missed the deadline before the delayed sample" (now () < soft);
      delay_next := true;
      let cancelled =
        match call w "read-file" [e; string "sample"; timeout] with
        | exception B.Cancelled -> true
        | _ -> false
      in
      check "the clock sample was not delayed across the deadline" !delayed;
      List.iter (function
        | F.Read {until; _} ->
          (* The host supplies whole milliseconds. Allow a millisecond
             for the boundary, rather than for the pause after sampling. *)
          check (Printf.sprintf "backend until exceeded the soft deadline by %.0f ms" ((until -. soft) *. 1000.))
            (until <= soft +. 0.001)
        | _ -> ()) (w.calls ());
      check "read-file did not cancel after the soft deadline" cancelled));
  test "a deadline during result making reports the successful read before cancellation" (fun () ->
    let on_result_clock = ref (fun () -> ()) in
    let result_clock = ref (fun () -> ()) in
    let processor () =
      let notify = !result_clock in
      result_clock := (fun () -> ());
      notify ();
      Sys.time ()
    in
    let read _ proceed =
      let answer = proceed () in
      (* Arm the notification only after the backend has obtained its answer.
         The result's allocation check samples the evaluation clock. *)
      result_clock := !on_result_clock;
      answer
    in
    let soft = 500 in
    world ~soft ~processor ~script:{F.script with read} (fun w ->
      write (w.contents / "sample") "bytes";
      let e = start w in
      on_result_clock := (fun () ->
        wait_until (w.started_at +. float_of_int soft /. 1000.);
        Test_native.soft_deadline w.session);
      (match call w "read-bytes" [e; string "sample"; timeout] with
       | exception B.Cancelled -> ()
       | _ -> failwith "read-bytes returned instead of raising cancellation");
      check "expected soft-deadline followed by the real read result"
        (w.events () = [
          R.Operation (1, Start {environment="box"}); Done (1, Started {start=1});
          Operation (2, Read_bytes {environment="box"; start=1; path="sample"});
          Soft_deadline; Done (2, Read {bytes=5})])))

let permissions () =
  test "read and export permission refusals are ordinary no-access errors" (fun () ->
    world (fun w ->
      mkdir (w.contents / "folder");
      write (w.contents / "folder/item") "item";
      let e = start w in
      let root = match w.calls () with
        | [Open _; Start {root; _}] -> root
        | _ -> failwith "no environment to change"
      in
      let read name path =
        fun () -> call w name [e; string path; timeout]
      in
      let from path () =
        let directory = call w "directory" [e; string path] in
        call w "start" [w.environment; with_directory "copy" directory; timeout]
      in
      Unix.chmod (root / "folder/item") 0;
      error ":test/no-access" "read-file: \"folder/item\" is closed by its permissions"
        (read "read-file" "folder/item");
      error ":test/no-access" "start: folder of box#1 holds \"item\", which its permissions close"
        (from "folder");
      Unix.chmod (root / "folder") 0;
      error ":test/no-access" "read-bytes: \"folder/item\" is closed by its permissions"
        (read "read-bytes" "folder/item");
      error ":test/no-access" "start: folder of box#1 holds \".\", which its permissions close"
        (from "folder");
      let no_access message = R.Error {category=":test/no-access"; message} in
      check "permission refusal report" (w.events () = [
        R.Operation (1, Start {environment="box"}); Done (1, Started {start=1});
        Operation (2, Read_file {environment="box"; start=1; path="folder/item"});
        Done (2, no_access "read-file: \"folder/item\" is closed by its permissions");
        Operation (3, Start {environment="box"});
        Done (3, no_access "start: folder of box#1 holds \"item\", which its permissions close");
        Operation (4, Read_bytes {environment="box"; start=1; path="folder/item"});
        Done (4, no_access "read-bytes: \"folder/item\" is closed by its permissions");
        Operation (5, Start {environment="box"});
        Done (5, no_access "start: folder of box#1 holds \".\", which its permissions close")]);
      check "backend changed the directory mode" ((Unix.lstat (root / "folder")).st_perm = 0);
      Unix.chmod (root / "folder") 0o700;
      check "backend changed the file mode" ((Unix.lstat (root / "folder/item")).st_perm = 0)))

let operation_deadline () =
  List.iter (fun (grace, long_enough) ->
    test (Printf.sprintf "backend expiration declares the soft deadline with %d ms grace" grace) (fun () ->
      let processor = ref 0. in
      let evaluation_budget = ref None in
      let run = function
        | F.Run {until; _} -> wait_until until; F.reply (Error Backend.Expired)
        | _ -> assert false
      in
      let read _ proceed =
        processor := 0.150;
        (* Make the budget check inside this operation, before it has a
           backend result. The short grace expires at this check. *)
        B.check (Option.get !evaluation_budget);
        proceed ()
      in
      let body = {|(def use-grace (fn* [started log clock]
        (try (n/run started {:arguments ["wait"] :directory "." :environment {} :input nil} 5000)
          (catch :default e (n/log log "caught"))
          (finally
            (n/log log "cleanup")
            (n/read-file started "f" 5000)
            (if (= (n/now clock) 1000) (n/log log "after read") (n/log log "bad time"))))))
|} in
      world ~body ~processor:(fun () -> !processor) ~soft:1000 ~grace
        ~script:{F.script with run; read} (fun w ->
          evaluation_budget := Some (E.budget w.eval);
          write (w.contents / "f") "text";
          let e = start w in
          (* This host arms no signal. The only possible request is the native
             operation's. Its cleanup simulates 150 ms of processor time. *)
          (match call w "grace" [e; w.log; w.clock] with
           | exception B.Cancelled when long_enough -> ()
           | exception B.Exhausted B.Grace when not long_enough -> ()
           | _ -> failwith "expected the session's cancellation and grace");
          check "session did not mark the soft deadline" (Test_native.soft_deadline_came w.session);
          let expected = [
            R.Operation (1, Start {environment="box"}); Done (1, Started {start=1});
            Operation (2, Run {environment="box"; start=1; arguments={|["wait"]|}});
            Soft_deadline; Done (2, Interrupted); Log "cleanup";
            Operation (3, Read_file {environment="box"; start=1; path="f"})] in
          if long_enough then
            check "wrong cancelled-operation or grace report"
              (w.events () = expected @ [Done (3, Read {bytes=4}); Log "after read"])
          else
            check "the read ended by the short grace must have no done" (w.events () = expected))))
    [300, true; 100, false]

let () =
  argument_checks (); value_checks (); results (); failures_and_time ();
  operation_boundaries (); permissions (); operation_deadline (); finish ()
