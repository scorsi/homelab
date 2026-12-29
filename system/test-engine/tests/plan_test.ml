open Test_support
module P = Test_projects
module F = Test_file
module Plan = Test_plan

let sorted = List.sort String.compare
let mkdir path = Unix.mkdir path 0o700
let node_text ref_ = Cas_ref.any_text (Cas_ref.Node ref_)
let site source line column : Sexp_value.location = { source; line; column }
let at path line column = Printf.sprintf "%s:%d:%d" path line column
let list_text items = String.concat " " (List.map (Printf.sprintf "%S") items)

(* The helpers are subprocesses of the operation under test. Each consumes one scripted
   answer; the log records what actually crossed exec, independently of the answer. *)
type answer =
  | Report of string
  | No_report
  | Output of string
  | Stream of string
  | Exit of int * string
  | Output_exit of string * int
  | Output_signal of string
  | Interrupt_read
  | Interrupt_build_wait
  | Unlink_exit of string
  | Signal
  | Install of [ `Empty | `Good | `Link | `Long_path ] * string

(* 4068 bytes in the package tree, 4090 under the run's inputs. *)
let long_directories = List.init 15 (fun _ -> String.make 255 'a') @ [String.make 223 'a']

let option name args = List.assoc name args

let rec options = function
  | key :: value :: rest when String.starts_with ~prefix:"--" key ->
    (key, value) :: options rest
  | _ -> []

let invocation args env input =
  Printf.sprintf "%s\n  environment: %s\n  stdin: %S\n" (list_text args) (list_text env) input

let await description predicate =
  let deadline = Test_linux.monotonic_time () +. 15. in
  let rec loop () =
    if not (predicate ()) then begin
      check description (Test_linux.monotonic_time () < deadline);
      Unix.sleepf 0.02;
      loop ()
    end in
  loop ()

let helper () =
  let args = Array.to_list Sys.argv in
  let control = Filename.dirname Sys.argv.(0) in
  let lock = Unix.openfile (control / "lock") [Unix.O_RDWR; Unix.O_CREAT] 0o600 in
  Unix.lockf lock Unix.F_TLOCK 0;
  let log = control / "calls" in
  let previous = read log in
  let count = Int.div (List.length (String.split_on_char '\n' previous)) 3 in
  let record = invocation args (Array.to_list (Unix.environment ()))
      (Unix.readlink "/proc/self/fd/0") in
  write log (previous ^ record);
  let answer : answer =
    In_channel.with_open_bin (control / string_of_int count) Marshal.from_channel in
  let opts = options (List.drop 2 args) in
  let signal () =
    Unix.kill (Unix.getpid ()) Sys.sigterm;
    failwith "fixture survived SIGTERM" in
  match answer with
  | Report bytes ->
    write (option "--emit" opts) bytes;
    print_endline "hit fixture"
  | No_report -> ()
  | Output bytes ->
    print_string bytes;
    flush stdout
  | Stream bytes ->
    print_string bytes;
    flush stdout;
    await "candidate output was not relayed before exit" (fun () ->
      String.ends_with ~suffix:bytes (read (control / ".." / "stdout")))
  | Interrupt_read ->
    write (control / "package.pid") (string_of_int (Unix.getpid ()));
    let ready = "candidate child ready\n" in
    print_string ready;
    flush stdout;
    (* Signal only after the parent started processing this pipe. *)
    await "candidate readiness line was not relayed" (fun () ->
      String.ends_with ~suffix:ready (read (control / ".." / "stdout")));
    Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
    Unix.set_nonblock Unix.stdout;
    Unix.kill (Unix.getppid ()) Sys.sigusr1;
    (* With no reader, a write must fail even if the buffer still has room. Give the
       parent ample time to unwind; a full pipe is not evidence that it closed. *)
    await "candidate stdout was not closed after the interruption" (fun () ->
      match Unix.single_write_substring Unix.stdout "!" 0 1 with
      | _ | exception Unix.Unix_error ((Unix.EAGAIN | Unix.EWOULDBLOCK), _, _) -> false
      | exception Unix.Unix_error (Unix.EPIPE, _, _) -> true);
    write (control / "package.pipe-closed") "closed\n"
  | Interrupt_build_wait ->
    write (control / "build.pid") (string_of_int (Unix.getpid ()));
    let parent = Unix.getppid () in
    let wchan = Printf.sprintf "/proc/%d/wchan" parent in
    (* Do not signal during process startup: that window is outside the wait
       guarantee. The parent cannot finish its wait while this child is alive. *)
    await "parent did not enter the build wait" (fun () -> String.trim (read wchan) = "do_wait");
    Unix.kill parent Sys.sigusr1;
    await "build wait did not receive the signal" (fun () ->
      not (absent (control / "build.interrupted")));
    write (control / "build.finished") "finished\n"
  | Exit (status, diagnostic) ->
    prerr_string diagnostic;
    flush stderr;
    exit status
  | Output_exit (output, status) -> print_string output; flush stdout; exit status
  | Output_signal output -> print_string output; flush stdout; signal ()
  | Unlink_exit diagnostic ->
    Unix.unlink Sys.argv.(0);
    prerr_string diagnostic;
    flush stderr;
    exit 1
  | Signal -> signal ()
  | Install (kind, output) ->
    let root = option "--root" opts in
    mkdir root;
    if kind <> `Empty then begin
      let bin = root / "bin" in
      mkdir bin;
      write (bin / "hlab-tool") "installed tool\n";
      write (root / "note") "installed\000note\n";
      (match kind with
       | `Empty | `Good -> ()
       | `Link -> Unix.symlink "../note" (bin / "unexpected")
       | `Long_path ->
       let cwd = Sys.getcwd () in
       Unix.chdir root;
       Fun.protect ~finally:(fun () -> Unix.chdir cwd) (fun () ->
         List.iter (fun component ->
           mkdir component;
           Unix.chdir component) long_directories;
         write "leaf" "long path"));
      (* Deliberately distinguish the owner's execute bit from the group's. *)
      Unix.chmod (bin / "hlab-tool") 0o545;
      Unix.chmod (root / "note") 0o454;
      Unix.chmod bin 0o555
    end;
    Unix.chmod root 0o555;
    print_string output;
    flush stdout

type fixture = {
  directory : string;
  request : Plan.request;
  control : string;
  core : string;
  testing : string;
}

let scenario_file f project = f.request.workspace / "system" / project / "test.sexp"
let source f project = f.request.workspace / "system" / project / "tests/modules/cases.sexp"
let work f = f.request.work
let log f = f.control / "calls"

let build_file project product =
  Printf.sprintf "(ns build {:project %S :product %S})\n" project product

let setup directory =
  let workspace = directory / "workspace" in
  let control = directory / "tools" in
  List.iter (fun path -> mkdir (directory / path))
    ["workspace"; "workspace/foundation"; "workspace/foundation/lexicon";
     "workspace/foundation/lexicon/modules"; "workspace/system"; "workspace/system/vocabulary";
     "workspace/system/vocabulary/modules"; "workspace/system/alpha"; "workspace/system/omega";
     "workspace/system/plain"; "workspace/system/alpha/tests"; "workspace/system/omega/tests";
     "workspace/system/alpha/tests/modules"; "workspace/system/omega/tests/modules";
     "workspace/system/omega/modules"; "tools"; "work"; "out"];
  List.iter (fun (path, project, product) ->
    write (workspace / path / "build.sexp") (build_file project product))
    ["foundation/lexicon", "lexicon", "sexp-lang"; "system/vocabulary", "vocabulary", "test";
     "system/alpha", "alpha", "alpha"; "system/omega", "omega", "omega";
     "system/plain", "plain", "plain"];
  let core = read "tests/fixtures/sexp-lang/core.sexp" in
  let testing = read "tests/fixtures/sexp-lang/test.sexp" in
  write (workspace / "foundation/lexicon/modules/core.sexp") core;
  write (workspace / "foundation/lexicon/modules/test.sexp") testing;
  write (workspace / "system/vocabulary/modules/core.sexp") (read "modules/core.sexp");
  let hlab_build = control / "hlab-build" and hlab_package = control / "hlab-package" in
  let executable = Unix.realpath Sys.executable_name in
  Unix.symlink executable hlab_build;
  Unix.symlink executable hlab_package;
  write (control / "calls") "";
  let request : Plan.request = {
    configuration = directory / "test config"; workspace; hlab_build; hlab_package;
    revision = String.make 40 'a';
    build_config = directory / "build config"; package_config = directory / "package config";
    store = directory / "store"; index = directory / "engine index";
    scratch = directory / "engine scratch"; trace = directory / "engine trace";
    work = directory / "work";
  } in
  {directory; request; control; core; testing}

let with_fixture name run =
  test name (fun () ->
    let dir = Filename.temp_file ~temp_dir:(Sys.getcwd ()) "planning-" ".test" in
    Unix.unlink dir;
    mkdir dir;
    match run (setup dir) with
    | () -> erase dir
    | exception e ->
      Printf.eprintf "fixture: %s\n%!" dir;
      raise e)

let script f answers =
  List.iteri (fun i answer ->
    Out_channel.with_open_bin (f.control / string_of_int i) (fun out ->
      Marshal.to_channel out answer [])) answers

let capture f run =
  let redirect path flags fd use =
    let original = Unix.dup ~cloexec:true fd in
    Fun.protect ~finally:(fun () -> Unix.dup2 original fd; Unix.close original) (fun () ->
      let file = Unix.openfile path (Unix.O_CLOEXEC :: flags) 0o600 in
      Fun.protect ~finally:(fun () -> Unix.close file) (fun () -> Unix.dup2 file fd);
      use ())
  in
  let output = f.directory / "stdout" and errors = f.directory / "stderr" in
  let input = f.directory / "stdin" in
  write input "the test driver has its own input\n";
  flush stdout;
  flush stderr;
  let log_flags = [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] in
  let result =
    redirect input [Unix.O_RDONLY] Unix.stdin (fun () ->
      redirect output log_flags Unix.stdout (fun () ->
        redirect errors log_flags Unix.stderr (fun () ->
          Fun.protect ~finally:(fun () -> flush stdout; flush stderr) run))) in
  result, read output, read errors

let commands f expected =
  text (String.concat "" (List.map (fun args -> invocation args [] "/dev/null") expected))
    (read (log f))

let build f project report labels =
  let r = f.request in
  [r.hlab_build; "artifacts"; "--config"; r.build_config; "--workspace"; r.workspace;
   "--store"; r.store; "--index"; r.index; "--scratch"; r.scratch; "--trace"; r.trace;
   "--system-consumer"; project; "--emit"; r.work / "requests" / report] @ labels

let candidate f platform labels =
  let r = f.request in
  [r.hlab_package; "candidate"; "--config"; r.package_config; "--workspace"; r.workspace;
   "--revision"; r.revision; "--platform"; platform; "--hlab-build"; r.hlab_build;
   "--build-config"; r.build_config; "--store"; r.store; "--index"; r.index;
   "--scratch"; r.scratch; "--trace"; r.trace; "--work"; r.work / "package"] @ labels

let install f ref_ root =
  [f.request.hlab_package; "install"; "--store"; f.request.store;
   "--candidate"; node_text ref_; "--root"; root]

let no_run f =
  check "planning made a run directory" (absent (work f / "run"));
  (* The kernel refuses rmdir for a nonempty directory, independently of the
     product's listing. Recreate it for cases that make a second request. *)
  let output = f.directory / "out" in
  (match Unix.rmdir output with
   | () -> mkdir output
   | exception Unix.Unix_error (Unix.ENOTEMPTY, _, _) -> failwith "planning left output");
  check "planning created the engine's index" (absent f.request.index);
  check "planning created the engine's scratch" (absent f.request.scratch)

let scenario ?(backend = "process") ?(env = "{}") ?(runner = "tool:run")
    ?(tests = "[\"good\"]") name namespace =
  Printf.sprintf
    "(defscenario %s {:asked :with-workspace :backend %S :environments %s :grace-ms 41 :limits {:depth 37 :memory-bytes 123456 :processor-ms 71} :namespace %S :runner %S :runner-memory-bytes 987654 :soft-deadline-ms 303 :tests %s})\n"
    name backend env namespace runner tests

let declarations f project forms =
  write (scenario_file f project)
    ("(ns test (:require [test.core :refer [defscenario]]))\n" ^ String.concat "" forms)

let standard_module namespace =
  Printf.sprintf "(ns %s (:require [sexp-lang.test :refer [deftest]]))\n(deftest good [] nil)\n"
    namespace

let two f later =
  declarations f "alpha" [scenario "early" "alpha.cases"];
  write (source f "alpha") (standard_module "alpha.cases");
  declarations f "omega" [later];
  write (source f "omega") (standard_module "omega.cases")

let later_labels = ["omega:later"; "alpha:early"]
let two_builds f =
  [build f "alpha" "alpha.report" ["tool:run"]; build f "omega" "omega.report" ["tool:run"]]

let declaration (d : Plan.declaration) =
  Printf.sprintf
    "{:backend %S :environments [%s] :grace-ms %d :limits {:depth %d :memory-bytes %d :processor-ms %d} :namespace %S :scenario %S :soft-deadline-ms %d :test %S}\n"
    d.backend (list_text d.environments) d.grace_ms d.limits.depth d.limits.memory_bytes
    d.limits.processor_ms d.namespace d.scenario d.soft_deadline_ms d.test

let module_path namespace =
  let letter c = c >= 'a' && c <= 'z' in
  let name part =
    let length = String.length part in
    length >= 1 && length <= 64 && letter part.[0]
    && String.for_all (fun c -> letter c || (c >= '0' && c <= '9') || c = '-') part in
  let parts = String.split_on_char '.' namespace in
  if String.length namespace > 255 || List.length parts < 2 || not (List.for_all name parts) then
    invalid_arg ("not a namespace name: " ^ namespace);
  "modules" / String.concat "/" parts ^ ".sexp"

let runner () : Plan.runner =
  let call evaluation = function
    | [cap] ->
      ignore (Sexp_eval.Capability.check evaluation cap);
      failwith "planning called a test procedure"
    | _ -> failwith "native dispatch bypassed its declared arity" in
  {interface = {namespace = "test.native"; natives = [{name = "probe"; arities = [Exactly 1]; call}]};
   handed = ["log"; "clock"]; backends = ["process", "linux-process"; "other", "other-host"];
   declaration; host_paths = (fun paths -> "test-host-paths 1\n" ^ String.concat "" (List.map (fun p -> p ^ "\000") paths));
   module_path}

let index ?(memory = 128_000_000.) ?(depth = 10_000) ?(time = 60_000.) f =
  let limits : P.limits = {time_ms = time; memory_bytes = memory; max_depth = depth} in
  match P.create ~limits ~root:f.request.workspace ~language_library:"foundation/lexicon" ~namespace_projects:[] with
  | Ok index -> index
  | Error diagnostic -> failwith (P.render diagnostic)

let plan ?memory ?depth ?time ?(runner_side = runner ())
    ?(capabilities = ["linux-process", true]) f labels =
  Plan.plan ~runner:runner_side ~capabilities (index ?memory ?depth ?time f) f.request labels

let planned = function Ok plan -> plan | Error d -> failwith (P.render d)

let refusal expected = function
  | Error diagnostic ->
    text expected (P.render diagnostic);
    if diagnostic.code = "test" then check "test diagnostic has a chain" (diagnostic.chain = [])
  | Ok _ -> failwith ("accepted: expected " ^ expected)

let reject ?memory ?depth ?time ?runner_side ?(stdout = "") ?(stderr = "") f labels expected calls =
  let result, output, errors = capture f (fun () -> plan ?memory ?depth ?time ?runner_side f labels) in
  refusal expected result;
  text stdout output;
  text stderr errors;
  commands f calls;
  no_run f

let located f project line name message =
  "error test " ^ at (scenario_file f project) line 14 ^ ": scenario " ^ name ^ ": " ^ message ^ "\n"

let later_error f = located f "omega" 2 "later"

(* HBLD 7/1. This writer uses the format, not the decoder in the product. *)
let uint bytes value = String.init bytes (fun i ->
  Char.chr ((value lsr (8 * i)) land 255))
let bstr s = uint 4 (String.length s) ^ s
let array l = uint 4 (List.length l) ^ String.concat "" l
let artifact ?(kind = "\003") ?(executable = false) ?(requirements = []) name ref_ =
  bstr name ^ kind ^ bstr "fixture" ^ "\000" ^ (if executable then "\001" else "\000")
  ^ Cas_ref.wire ref_ ^ array requirements
let target ?(producer = "\001" ^ bstr "fixture" ^ bstr "x86_64-linux") label exports =
  bstr label ^ producer ^ array exports
let report project targets = "HBLD\007\001" ^ bstr project ^ array targets

let runner_bytes = "scenario runner\000bytes\n"
let sidecar_bytes = "sidecar\n"
let runner_ref () = Store.hash_bytes runner_bytes
let sidecar_ref () = Store.hash_bytes sidecar_bytes
let runner_exports () =
  [artifact ~kind:"\001" ~executable:true
     ~requirements:["\002" ^ bstr "unused-host-need" ^ bstr "/optional/path"]
     "run" (runner_ref ());
   artifact "sidecar" (sidecar_ref ())]

let normal_report project = Report (report project [target "tool:run" (runner_exports ())])
let file_content path name =
  Printf.sprintf "{:path %S :target \"tool:files\" :artifact %S}" path name
let dir_content path = Printf.sprintf "{:directory %S :target \"tool:files\"}" path
let root_content path platform packages =
  Printf.sprintf "{:directory %S :platform %S :packages [%s]}" path platform (list_text packages)
let environment contents = "{\"box\" [" ^ String.concat " " contents ^ "]}"

let finding_and_backend () =
  List.iter (fun (name, label, expected) ->
    with_fixture name (fun f ->
      two f (scenario "later" "omega.cases");
      reject f [label; "alpha:early"] ("error test " ^ expected ^ "\n") []))
    ["P2 unknown project", "zeta:later", "unknown project zeta in zeta:later";
     "P2 project without test file", "plain:later", "project plain has no test file";
     "P2 unknown scenario", "omega:unknown", "unknown scenario omega:unknown"];
  with_fixture "P2 refused test file" (fun f ->
    two f (scenario "later" "omega.cases");
    let path = scenario_file f "omega" in
    write path "(ns test {:unknown true})\n";
    reject f later_labels
      ("error evaluation-invalid " ^ at path 1 10 ^ ": unknown attribute :unknown of a test file\n"
       ^ "  evaluating " ^ path ^ "\n") []);
  with_fixture "P3 unknown backend precedes a missing namespace" (fun f ->
    two f (scenario ~backend:"unknown" "later" "omega.missing");
    reject f later_labels (later_error f "unknown backend \"unknown\"") []);
  with_fixture "P3 unstated capability precedes a missing namespace" (fun f ->
    two f (scenario ~backend:"other" "later" "omega.missing");
    let result, output, errors = capture f (fun () -> plan f later_labels) in
    let expected = "error config " ^ f.request.configuration ^
      ": missing capability other-host, which backend other requires\n" in
    refusal expected result;
    (match result with
     | Error diagnostic ->
       check "configuration diagnostic must carry its path in file"
         (diagnostic.code = "config" && diagnostic.file = Some f.request.configuration
          && diagnostic.location = None && diagnostic.chain = [])
     | Ok _ -> failwith "accepted an unstated capability");
    text "" output;
    text "" errors;
    commands f [];
    no_run f);
  with_fixture "invalid request label" (fun f ->
    two f (scenario "later" "omega.cases");
    invalid_argument (fun () -> plan f ["omega"]);
    commands f [];
    no_run f)

let loading code place message namespace =
  Printf.sprintf "error evaluation-%s %s: %s\n  loading %s for the scenario omega:later\n"
    code place message namespace

let namespace_checks () =
  with_fixture "P4 missing namespace at the scenario" (fun f ->
    two f (scenario "later" "omega.missing");
    reject f later_labels
      (loading "load" (at (scenario_file f "omega") 2 14)
         "namespace omega.missing cannot be found: no project of product omega has modules/missing.sexp"
         "omega.missing") []);
  with_fixture "P4 namespace memory limit at the scenario" (fun f ->
    two f (scenario "later" "omega.cases");
    (* A file-size limit is deterministic and does not depend on scheduler delays. *)
    write (source f "omega") (standard_module "omega.cases" ^ String.make 8_000_000 ' ');
    reject ~memory:8_000_000. f later_labels
      (loading "memory-limit" (at (scenario_file f "omega") 2 14)
         "evaluation exceeded its memory limit" "omega.cases") []);
  with_fixture "P4 namespace depth limit at the scenario" (fun f ->
    two f (scenario "later" "omega.cases");
    write (source f "omega")
      (standard_module "omega.cases" ^ String.make 300 '[' ^ "nil" ^ String.make 300 ']' ^ "\n");
    reject ~depth:256 f later_labels
      (loading "depth-limit" (at (scenario_file f "omega") 2 14)
         "evaluation exceeded its depth limit" "omega.cases") []);
  with_fixture "P4 namespace time limit at the scenario" (fun f ->
    two f (scenario "later" "omega.cases");
    let runner_side = runner () in
    (* One slow native returning nil makes the test independent of processor speed.
       Two seconds leave room for the other evaluations even on a loaded machine. *)
    let slow : Sexp_eval.native_definition = {
      name = "slow"; arities = [Exactly 0]; call = (fun _ _ -> Unix.sleepf 2.5; Sexp_value.Nil);
    } in
    let interface = runner_side.interface in
    let runner_side = {runner_side with interface = {interface with natives = slow :: interface.natives}} in
    write (source f "omega")
      "(ns omega.cases (:require [test.native :refer [slow]] [sexp-lang.test :refer [deftest]]))\n(def marker (slow))\n(deftest good [] nil)\n";
    reject ~time:2_000. ~runner_side f later_labels
      (loading "time-limit" (at (scenario_file f "omega") 2 14)
         "evaluation exceeded its time limit" "omega.cases") []);
  with_fixture "P4 namespace is outside tests/modules" (fun f ->
    two f (scenario "later" "omega.cases");
    Unix.rename (source f "omega") (f.request.workspace / "system/omega/modules/cases.sexp");
    reject f later_labels
      (later_error f "omega.cases is not under tests/modules of omega") []);
  with_fixture "P4 namespace states an export" (fun f ->
    two f (scenario "later" "omega.cases");
    write (source f "omega")
      "(ns omega.cases {:export :public} (:require [sexp-lang.test :refer [deftest]]))\n(deftest good [] nil)\n";
    reject f later_labels
      ("error test " ^ at (source f "omega") 1 1
       ^ ": omega.cases is under tests/modules and states an :export\n") []);
  with_fixture "P4 earlier test name is the first undefined test" (fun f ->
    two f (scenario ~tests:"[\"good\" \"missing\" \"earlier\"]" "later" "omega.cases");
    reject f later_labels
      (later_error f "omega.cases defines no test missing") []);
  with_fixture "P4 later load failure comes before an earlier missing test" (fun f ->
    two f (scenario "later" "omega.missing");
    declarations f "alpha" [scenario ~tests:"[\"missing\"]" "early" "alpha.cases"];
    reject f later_labels
      (loading "load" (at (scenario_file f "omega") 2 14)
         "namespace omega.missing cannot be found: no project of product omega has modules/missing.sexp"
         "omega.missing") []);
  with_fixture "P4 later misspelling comes before the test it leaves unheld" (fun f ->
    declarations f "omega"
      [scenario ~tests:"[\"misspelled\"]" "later" "omega.cases";
       scenario "early" "omega.cases"];
    write (source f "omega")
      (standard_module "omega.cases" ^ "(deftest intended [] nil)\n");
    reject f ["omega:later"; "omega:early"]
      (later_error f "omega.cases defines no test misspelled") []);
  with_fixture "P4 first invalid namespace name in closure order" (fun f ->
    two f (scenario "later" "omega.cases");
    let modules = Filename.dirname (source f "omega") in
    write (modules / "z_bad.sexp") "(ns omega.z_bad)\n";
    write (modules / "a_bad.sexp") "(ns omega.a_bad)\n";
    write (source f "omega")
      "(ns omega.cases (:require [omega.z_bad] [omega.a_bad] [sexp-lang.test :refer [deftest]]))\n(deftest good [] nil)\n";
    reject f later_labels (later_error f "omega.z_bad is not a namespace name") []);
  with_fixture "P4 function checks precede parameter checks for every test" (fun f ->
    two f (scenario ~tests:"[\"good\" \"bad\"]" "later" "omega.cases");
    write (source f "omega")
      "(ns omega.cases (:require [sexp-lang.test :refer [deftest]]))\n(deftest good [wrong] nil)\n(def ^{:test true} bad 1)\n";
    reject f later_labels
      ("error test " ^ at (source f "omega") 3 20 ^ ": omega.cases/bad is not a function\n") []);
  with_fixture "P4 parameters come from the first metadata vector" (fun f ->
    two f (scenario "later" "omega.cases");
    write (source f "omega")
      "(ns omega.cases)\n(def ^{:test true :arglists (quote ([metadata-name] [log]))}\n  good (fn* [] nil))\n";
    reject f later_labels
      ("error test " ^ at (source f "omega") 3 3
       ^ ": omega.cases/good: the parameter metadata-name is neither an environment of the scenario later nor one of log, clock\n") []);
  with_fixture "P4 non-vector first arglists item gives no parameters" (fun f ->
    two f (scenario "later" "omega.cases");
    write (source f "omega")
      "(ns omega.cases)\n(def ^{:test true :arglists (quote (not-a-vector [unknown]))} good (fn* [also-unknown] nil))\n";
    script f [normal_report "omega"];
    let result, output, errors = capture f (fun () -> plan f ["omega:later"]) in
    (match planned result with
     | [run] -> text "good" run.test
     | _ -> failwith "expected one planned run");
    text "hit fixture\n" output;
    text "" errors;
    commands f [build f "omega" "omega.report" ["tool:run"]];
    no_run f);
  List.iter (fun (name, body, line, column, expected) ->
    with_fixture name (fun f ->
      two f (scenario "later" "omega.cases");
      write (source f "omega")
        ("(ns omega.cases (:require [sexp-lang.test :refer [deftest]]))\n" ^ body);
      reject f later_labels
        ("error test " ^ at (source f "omega") line column ^ ": " ^ expected ^ "\n") []))
    ["P4 unmarked function", "(def good (fn* [] nil))\n", 2, 6, "omega.cases/good is not a test";
     "P4 marked non-function", "(def ^{:test true} good 1)\n", 2, 20, "omega.cases/good is not a function";
     "P4 invalid parameter in parameter order", "(deftest good [clock wrong extra] nil)\n", 2, 10,
       "omega.cases/good: the parameter wrong is neither an environment of the scenario later nor one of log, clock";
     "P4 unheld tests in definition order", "(deftest good [] nil)\n(deftest stray [] nil)\n(deftest earlier [] nil)\n",
       3, 10, "omega.cases/stray is a test that no scenario of omega holds"];
  List.iter (fun (name, body, line, column, message) ->
    with_fixture name (fun f ->
      two f (scenario "later" "omega.cases");
      write (source f "omega")
        ("(ns omega.cases (:require [test.native :as n :refer [probe]]))\n" ^ body);
      reject f later_labels
        (loading "analysis" (at (source f "omega") line column) message "omega.cases") []))
    ["P4 unknown operation", "(def good (fn* [log] (n/unknown log)))\n",
       2, 23, "unresolved symbol: n/unknown";
     "P4 wrong native arity", "(def good (fn* [] (probe)))\n",
       2, 19, "wrong number of arguments (0) passed to probe";
     "P4 wrong definition arity", "(defn helper [x] x)\n(def good (fn* [] (helper)))\n",
       3, 19, "wrong number of arguments (0) passed to helper"];
  with_fixture "P4 a top-level operation has no capability" (fun f ->
    two f (scenario "later" "omega.cases");
    write (source f "omega")
      "(ns omega.cases (:require [test.native :refer [probe]]))\n(def marker (probe nil))\n";
    let place = at (source f "omega") 2 13 in
    reject f later_labels
      ("error evaluation-runtime " ^ place ^ ": expected a capability, not a nil\n"
       ^ "  in probe (" ^ place ^ ")\n  loading omega.cases for the scenario omega:later\n") [])

exception Build_wait_interrupted

let build_wait_interruption f =
  two f (scenario "later" "omega.cases");
  script f [Interrupt_build_wait];
  let mask () = List.sort compare (Unix.sigprocmask Unix.SIG_BLOCK []) in
  let original_mask = mask () in
  let handler = Sys.signal Sys.sigusr1 (Sys.Signal_handle (fun _ ->
    write (f.control / "build.interrupted") "interrupted\n";
    raise Build_wait_interrupted)) in
  let pid_file = f.control / "build.pid" in
  Fun.protect
    ~finally:(fun () ->
      Sys.set_signal Sys.sigusr1 handler;
      ignore (Unix.sigprocmask Unix.SIG_SETMASK original_mask);
      if not (absent pid_file) then stop (int_of_string (read pid_file)))
    (fun () ->
      let interrupted, output, errors = capture f (fun () ->
        match plan f later_labels with
        | _ -> false
        | exception Build_wait_interrupted -> true) in
      check ("the handler did not interrupt the build wait: " ^ errors) interrupted;
      check "planning did not restore the caller's signal mask" (mask () = original_mask);
      let pid = int_of_string (read pid_file) in
      (match Unix.waitpid [Unix.WNOHANG] pid with
       | exception Unix.Unix_error (Unix.ECHILD, _, _) -> ()
       | _ -> failwith "planning returned without waiting for the interrupted build process");
      text "finished\n" (read (f.control / "build.finished"));
      text "" output;
      text "" errors;
      commands f [build f "alpha" "alpha.report" ["tool:run"]];
      no_run f)

let build_refusals () =
  with_fixture "P5 a handler that interrupts the build wait leaves no child" build_wait_interruption;
  with_fixture "P5 requests entry is not a directory" (fun f ->
    two f (scenario "later" "omega.cases");
    let path = work f / "requests" in
    write path "not a directory";
    reject f later_labels ("error system " ^ path ^ ": Not a directory\n") []);
  with_fixture "P5 build cannot start" (fun f ->
    two f (scenario "later" "omega.cases");
    Unix.unlink f.request.hlab_build;
    reject f later_labels
      ("error build cannot run " ^ f.request.hlab_build ^ ": No such file or directory\n") []);
  List.iter (fun (name, answer, message, stderr) ->
    with_fixture name (fun f ->
      two f (scenario "later" "omega.cases");
      let answer = answer () in
      script f [normal_report "alpha"; answer];
      let stdout = match answer with Report _ -> "hit fixture\nhit fixture\n" | _ -> "hit fixture\n" in
      reject ~stdout ~stderr f later_labels
        ("error build " ^ message ^ "\n") (two_builds f)))
    ["P5 build exits", (fun () -> Exit (7, "error execution fixture failed\n")),
       "hlab-build artifacts for project omega exited with status 7", "error execution fixture failed\n";
     "P5 build is killed", (fun () -> Signal),
       "hlab-build artifacts for project omega was killed by signal 15", "";
     "P5 build writes no report", (fun () -> No_report),
       "artifact report for project omega: No such file or directory", "";
     "P5 malformed report", (fun () -> Report "unrelated bytes"),
       "artifact report for project omega: not an artifact report", "";
     "P5 oversized artifact reference", (fun () ->
       let reference = Option.get (Cas_ref.of_text
         ("blob,4611686018427387904,b3:" ^ String.make 64 'a')) in
       Report (report "omega" [target "tool:run" [artifact ~kind:"\001" ~executable:true "run" reference]])),
       "artifact report for project omega: number too large", "";
     "P5 empty report", (fun () -> Report (report "omega" [])),
       "artifact report for project omega: no target", "";
     "P5 wrong report consumer", (fun () -> normal_report "alpha"),
       "artifact report for project omega: consumer is alpha", "";
     "P5 different report labels", (fun () -> Report (report "omega" [target "tool:other" []])),
       "artifact report for project omega: targets differ from those asked", ""];
  with_fixture "P5 status 1 from the only scenario of a project" (fun f ->
    two f (scenario ~runner:"tool:private" "later" "omega.cases");
    let stderr = "error graph consumer omega: dependency tool:private is not exported\n" in
    script f [normal_report "alpha"; Exit (1, stderr)];
    reject ~stdout:"hit fixture\n" ~stderr f later_labels
      (later_error f "hlab-build refused its labels or could not build them")
      [build f "alpha" "alpha.report" ["tool:run"]; build f "omega" "omega.report" ["tool:private"]]);
  List.iter (fun (name, second, expected_error, hits, errors) ->
    with_fixture name (fun f ->
      let stderr = "error graph consumer omega: unknown target tool:unknown\n" in
      declarations f "omega"
        [scenario ~runner:"tool:unknown" "later" "omega.cases"; scenario "early" "omega.cases"];
      write (source f "omega") (standard_module "omega.cases");
      script f [Exit (1, stderr); normal_report "omega"; second stderr];
      reject ~stdout:hits ~stderr:(errors stderr) f ["omega:later"; "omega:early"]
        (expected_error f)
        [build f "omega" "omega.report" ["tool:run"; "tool:unknown"];
         build f "omega" "omega.early.report" ["tool:run"];
         build f "omega" "omega.later.report" ["tool:unknown"]]))
    ["P5 unknown target located after ordered retries", (fun err -> Exit (1, err)),
       (fun f -> later_error f "hlab-build refused its labels or could not build them"),
       "hit fixture\n", (fun err -> err ^ err);
     "P5 aggregate status 1 with no failing retry",
       (fun _ -> Report (report "omega" [target "tool:unknown" (runner_exports ())])),
       (fun _ -> "error build hlab-build artifacts for project omega exited with status 1\n"),
       "hit fixture\nhit fixture\n", Fun.id;
     "P5 signal during a retry stops search without a location", (fun _ -> Signal),
       (fun _ -> "error build hlab-build artifacts for project omega was killed by signal 15\n"),
       "hit fixture\n", Fun.id];
  with_fixture "P5 retry cannot start and refusal is unlocated" (fun f ->
    let stderr = "error graph consumer omega: unknown target tool:unknown\n" in
    declarations f "omega"
      [scenario "early" "omega.cases"; scenario ~runner:"tool:unknown" "later" "omega.cases"];
    write (source f "omega") (standard_module "omega.cases");
    script f [Unlink_exit stderr];
    reject ~stderr f ["omega:later"; "omega:early"]
      ("error build cannot run " ^ f.request.hlab_build ^ ": No such file or directory\n")
      [build f "omega" "omega.report" ["tool:run"; "tool:unknown"]])

let artifact_checks () =
  with_fixture "P5 runner from a target without a toolchain counts like another" (fun f ->
    two f (scenario ~runner:"tool:files" "later" "omega.cases");
    let executable = artifact ~kind:"\001" ~executable:true "run" (runner_ref ()) in
    let no_toolchain = target ~producer:"\000" "tool:files" [executable] in
    script f [normal_report "alpha"; Report (report "omega" [no_toolchain])];
    let result, output, errors = capture f (fun () -> plan f later_labels) in
    (match planned result with
     | [early; later] ->
       text "alpha:early" early.scenario.label;
       text "omega:later" later.scenario.label;
       text "runner/run" later.program;
       let runner_files = List.filter (fun (file : Plan.file) ->
         String.starts_with ~prefix:"runner/" file.path) later.files in
       check "the runner must have exactly the reported executable"
         (runner_files = [{path = "runner/run"; executable = true; source = Artifact (runner_ref ())}])
     | _ -> failwith "expected two planned runs");
    text "hit fixture\nhit fixture\n" output;
    text "" errors;
    commands f [build f "alpha" "alpha.report" ["tool:run"]; build f "omega" "omega.report" ["tool:files"]];
    no_run f);
  let env contents = environment contents in
  let exports = [artifact "data" (sidecar_ref ()); artifact ~executable:true "exec" (runner_ref ())] in
  List.iter (fun (name, environment, runner, expected) ->
    with_fixture name (fun f ->
      two f (scenario ~env:environment "later" "omega.cases");
      let labels, targets =
        if environment = "{}" then ["tool:run"], [target "tool:run" runner]
        else ["tool:files"; "tool:run"], [target "tool:files" exports; target "tool:run" runner] in
      script f [normal_report "alpha"; Report (report "omega" targets)];
      reject ~stdout:"hit fixture\nhit fixture\n" f later_labels (later_error f expected)
        [build f "alpha" "alpha.report" ["tool:run"]; build f "omega" "omega.report" labels]))
    ["P5 runner has no executable kind even with an executable flag", "{}", [artifact ~executable:true "log" (runner_ref ())],
       "runner tool:run exports 0 artifacts of the kind executable, not one";
     "P5 runner executable kind without its executable flag", "{}", [artifact ~kind:"\001" "run" (runner_ref ())],
       "runner tool:run exports 0 artifacts of the kind executable, not one";
     "P5 runner has multiple executable kinds", "{}",
       runner_exports () @ [artifact ~kind:"\001" ~executable:true "z" (runner_ref ())],
       "runner tool:run exports 2 artifacts of the kind executable, not one";
     "P5 missing artifact in first bytewise environment and content order",
       "{\"z\" [" ^ file_content "x" "other" ^ "] \"box\" [" ^ file_content "ok" "data"
       ^ " " ^ file_content "x" "absent" ^ " " ^ file_content "y" "also-absent" ^ "]}",
       runner_exports (), "environment \"box\": content 2: target tool:files exports no artifact \"absent\"";
     "P5 duplicate file paths in bytewise order",
       env [file_content "z" "data"; file_content "z" "exec"; file_content "a/data" "data"; dir_content "a"],
       runner_exports (), "environment \"box\": \"a/data\" is placed twice";
     "P5 file is also a directory",
       env [file_content "z" "data"; file_content "z/note" "data"; file_content "a" "data"; dir_content "a"],
       runner_exports (), "environment \"box\": \"a\" is both a file and a directory";
     "P5 root contains a file from another content",
       env [root_content "installed" "linux" ["tool:kit"]; file_content "installed/note" "data"],
       runner_exports (), "environment \"box\": \"installed/note\" is placed twice";
     "P5 file at a root's directory",
       env [root_content "installed" "linux" ["tool:kit"]; file_content "installed" "data"],
       runner_exports (), "environment \"box\": \"installed\" is both a file and a directory";
     "P5 placed twice comes first at the same path",
       env [file_content "a/b" "data"; file_content "a" "data"; file_content "a" "exec"],
       runner_exports (), "environment \"box\": \"a\" is placed twice";
     "P5 roots cannot share a path",
       env [root_content "installed" "linux" ["tool:kit"]; root_content "installed" "other" ["tool:kit"];
            file_content "note" "data"],
       runner_exports (), "environment \"box\": \"installed\" is placed twice"]

let fake_node ?(size = "23") byte =
  let hex = String.concat "" (List.init 64 (fun _ -> byte)) in
  match Cas_ref.any_of_text ("node," ^ size ^ ",b3:" ^ hex) with
  | Some (Node ref_) -> ref_
  | _ -> failwith "invalid fixture node"

let pkg_a = fake_node "3"
let pkg_z = fake_node "2"
let candidate_a = fake_node "1"
let candidate_b = fake_node "4"
let candidate_z = fake_node "5"
let package_line label ref_ = "package " ^ label ^ " " ^ node_text ref_ ^ "\n"
let candidate_line ref_ = "candidate " ^ node_text ref_ ^ "\n"
let installed_line ref_ = "installed " ^ node_text ref_ ^ "\n"
let first_candidate = package_line "tool:a" pkg_a ^ candidate_line candidate_a

let package_fixture f =
  declarations f "alpha"
    [scenario ~env:(environment [root_content "base" "a-linux" ["tool:a"]]) "early" "alpha.cases"];
  write (source f "alpha") (standard_module "alpha.cases")

exception Package_read_interrupted

let package_interruption f =
  package_fixture f;
  script f [normal_report "alpha"; Interrupt_read];
  let handler = Sys.signal Sys.sigusr1 (Sys.Signal_handle (fun _ -> raise Package_read_interrupted)) in
  let pid_file = f.control / "package.pid" in
  Fun.protect
    ~finally:(fun () ->
      Sys.set_signal Sys.sigusr1 handler;
      if not (absent pid_file) then stop (int_of_string (read pid_file)))
    (fun () ->
      let interrupted, output, errors = capture f (fun () ->
        match plan f ["alpha:early"] with
        | _ -> false
        | exception Package_read_interrupted -> true) in
      check "the signal handler did not interrupt the package read" interrupted;
      let pid = int_of_string (read pid_file) in
      (match Unix.waitpid [Unix.WNOHANG] pid with
       | exception Unix.Unix_error (Unix.ECHILD, _, _) -> ()
       | _ -> failwith "planning returned without waiting for the interrupted package process");
      text "closed\n" (read (f.control / "package.pipe-closed"));
      text "hit fixture\ncandidate child ready\n" output;
      text "" errors;
      commands f [build f "alpha" "alpha.report" ["tool:run"]; candidate f "a-linux" ["tool:a"]];
      no_run f)

let package_read_fault ~injected f =
  package_fixture f;
  script f [normal_report "alpha"; Output_exit ("candidate read failure marker\n", 12)];
  let message =
    if injected then "hlab-package candidate: Input/output error"
    else "hlab-package candidate exited with status 12" in
  reject ~stdout:"hit fixture\ncandidate read failure marker\n" f ["alpha:early"]
    ("error package " ^ message ^ "\n")
    [build f "alpha" "alpha.report" ["tool:run"]; candidate f "a-linux" ["tool:a"]]

let package_refusals () =
  let oversized = fake_node ~size:"4611686018427387904" "6" in
  let setup f =
    package_fixture f;
    declarations f "omega"
      [scenario ~env:(environment [root_content "base" "z-linux" ["tool:z"]]) "later" "omega.cases"];
    write (source f "omega") (standard_module "omega.cases")
  in
  with_fixture "P6 regular file at WORK/package is refused before starting package" (fun f ->
    package_fixture f;
    let path = work f / "package" in
    write path "not a directory";
    script f [normal_report "alpha"; Output first_candidate];
    let result, output, errors = capture f (fun () -> plan f ["alpha:early"]) in
    refusal ("error system " ^ path ^ ": Not a directory\n") result;
    commands f [build f "alpha" "alpha.report" ["tool:run"]];
    text "hit fixture\n" output;
    text "" errors;
    text "not a directory" (read path);
    no_run f);
  with_fixture "P6 interrupted package read closes stdout and reaps the child" package_interruption;
  with_fixture "P6 package program cannot start" (fun f ->
    setup f;
    script f [normal_report "alpha"; normal_report "omega"];
    Unix.unlink f.request.hlab_package;
    reject ~stdout:"hit fixture\nhit fixture\n" f later_labels
      ("error package cannot run " ^ f.request.hlab_package ^ ": No such file or directory\n") (two_builds f));
  List.iter (fun (name, answer, stdout, stderr, message) ->
    with_fixture name (fun f ->
      setup f;
      script f [normal_report "alpha"; normal_report "omega"; Output first_candidate; answer];
      reject ~stdout:("hit fixture\nhit fixture\n" ^ first_candidate ^ stdout) ~stderr f later_labels
        ("error package " ^ message ^ "\n")
        (two_builds f @ [candidate f "a-linux" ["tool:a"]; candidate f "z-linux" ["tool:z"]])))
    (["P6 candidate exits", Exit (9, "error package fixture failed\n"), "", "error package fixture failed\n",
       "hlab-package candidate exited with status 9";
      "P6 candidate is killed", Signal, "", "", "hlab-package candidate was killed by signal 15";
      "P6 exit status precedes malformed output", Output_exit ("candidate truncated", 12),
       "candidate truncated", "", "hlab-package candidate exited with status 12";
      "P6 signal precedes malformed output", Output_signal "candidate truncated",
       "candidate truncated", "", "hlab-package candidate was killed by signal 15"]
     @ List.map (fun (name, output) ->
       name, Output output, output, "", "hlab-package candidate: unexpected output")
       ["P6 no candidate line", package_line "tool:z" pkg_z ^ "candidate-not-a-record\n";
        "P6 no package line", candidate_line candidate_z;
        "P6 multiple candidate lines", package_line "tool:z" pkg_z ^ candidate_line candidate_z ^ candidate_line candidate_a;
        "P6 invalid package label", package_line "not-a-label" pkg_z ^ candidate_line candidate_z;
        "P6 invalid package reference kind", "package tool:z " ^ Cas_ref.text (runner_ref ()) ^ "\n" ^ candidate_line candidate_z;
        "P6 oversized package reference", package_line "tool:z" oversized ^ candidate_line candidate_z;
        "P6 oversized candidate reference", package_line "tool:z" pkg_z ^ candidate_line oversized;
        "P6 malformed candidate reference", package_line "tool:z" pkg_z ^ "candidate not-a-reference\n";
        "P6 extra field in candidate line", package_line "tool:z" pkg_z ^ "candidate " ^ node_text candidate_z ^ " extra\n";
        "P6 candidate line cut at EOF", package_line "tool:z" pkg_z ^ "candidate " ^ node_text candidate_z;
        "P6 package line cut at EOF", candidate_line candidate_z ^ "package tool:z " ^ node_text pkg_z])

let contents_bytes = "selected\000fixture\n"
let contents_ref () = Store.hash_bytes contents_bytes
let scenario_source = {|(ns alpha.cases (:require [sexp-lang.test :refer [deftest]]
                              [alpha.helper :as h] [test.native :as n]))
(deftest good [box clock log] (n/probe log))
(deftest verify-helper [box] h/value)
(deftest spare [] nil)
|}
let dependency_source = "(ns alpha.helper)\n(def value 17)\n"
let simple_source = standard_module "omega.cases"

let artifact_file path executable ref_ : Plan.file = {path; executable; source = Artifact ref_}
let bytes_file path bytes : Plan.file = {path; executable = false; source = Bytes bytes}
let root directory candidate packages : Plan.root = {directory; candidate; packages}

let runner_files () =
  [artifact_file "runner/run" true (runner_ref ());
   artifact_file "runner/sidecar" false (sidecar_ref ())]

let expected_scenario f project name line environments tests : F.scenario =
  {name; label = project ^ ":" ^ name; asked = With_workspace; backend = "process"; environments;
   grace_ms = 41; limits = {depth = 37; memory_bytes = 123456; processor_ms = 71};
   namespace = project ^ ".cases"; runner = "tool:run"; runner_memory_bytes = 987654;
   soft_deadline_ms = 303; tests; defined_at = site (scenario_file f project) line 14}

(* A key oracle for this fixture from reuse.md: the values are hand-specified, and
   the encoder calls neither Test_plan nor Test_key. *)
let expected_key ~given files roots results =
  let file (f : Plan.file) =
    let ref_ = match f.source with
      | Artifact ref_ -> ref_
      | Bytes bytes -> Store.hash_bytes bytes in
    f.path, "\001" ^ bstr f.path ^ (if f.executable then "\001" else "\000") ^ Cas_ref.wire ref_
  in
  let root (r : Plan.root) =
    let refs = List.map (fun ref_ -> Cas_ref.any_wire (Cas_ref.Node ref_)) r.packages in
    r.directory, "\002" ^ bstr r.directory ^ array refs in
  let given = List.map (fun (path, bytes) ->
    path, "\003" ^ bstr path ^ Cas_ref.wire (Store.hash_bytes bytes)) given in
  let inputs = List.map file files @ List.map root roots @ given |> List.sort compare |> List.map snd in
  let bytes =
    "homelab-test-run-key\000HTST\001\002" ^ bstr "runner/run" ^ array [] ^ array []
    ^ uint 8 344 ^ uint 8 987654 ^ "\001" ^ array (List.map bstr (sorted results)) ^ array inputs in
  Blake3_digest.wire (Store.blake3 bytes)
  |> String.to_seq |> Seq.map (fun c -> Printf.sprintf "%02x" (Char.code c)) |> List.of_seq |> String.concat ""

let expected_plan ?(given = []) f (scenario : F.scenario) test environment_text content_files roots : Plan.planned =
  let project, module_files =
    if scenario.namespace = "alpha.cases" then
      "alpha", [bytes_file "modules/alpha/cases.sexp" scenario_source;
                bytes_file "modules/alpha/helper.sexp" dependency_source]
    else "omega", [bytes_file "modules/omega/cases.sexp" simple_source] in
  let bytes =
    Printf.sprintf
      "{:backend \"process\" :environments %s :grace-ms 41 :limits {:depth 37 :memory-bytes 123456 :processor-ms 71} :namespace \"%s.cases\" :scenario \"%s\" :soft-deadline-ms 303 :test %S}\n"
      environment_text project scenario.label test in
  let files = bytes_file "declaration.sexp" bytes
    :: content_files @ module_files @
       [bytes_file "modules/sexp-lang/core.sexp" f.core; bytes_file "modules/sexp-lang/test.sexp" f.testing]
    @ runner_files () in
  let files = List.sort (fun (a : Plan.file) (b : Plan.file) -> String.compare a.path b.path) files in
  let result_files = match environment_text with
    | "[\"box\" \"z\"]" ->
      ["report"; "environment-box.stderr"; "environment-box.stdout"; "environment-z.stderr"; "environment-z.stdout"]
    | "[\"box\"]" -> ["report"; "environment-box.stderr"; "environment-box.stdout"]
    | _ -> ["report"] in
  let key = Test_key.of_hex (expected_key ~given files roots result_files) in
  {scenario; test; capability = "linux-process"; program = "runner/run"; deadline_ms = 344;
   memory_bytes = 987654; result_files; files; roots; key}

(* The key of a run of a scenario asked with the workspace. *)
let key_of (planned : Plan.planned) = Option.get planned.key
let hex_key planned = Test_key.hex (key_of planned)

let inspect_plan (wanted : Plan.planned) (actual : Plan.planned) =
  text wanted.scenario.label actual.scenario.label;
  check "scenario fields or source location differ" (actual.scenario = wanted.scenario);
  text wanted.test actual.test;
  text wanted.capability actual.capability;
  text wanted.program actual.program;
  check "hard deadline differs" (actual.deadline_ms = wanted.deadline_ms);
  check "runner memory bound differs" (actual.memory_bytes = wanted.memory_bytes);
  text (list_text wanted.result_files) (list_text actual.result_files);
  text (list_text (List.map (fun (f : Plan.file) -> f.path) wanted.files))
    (list_text (List.map (fun (f : Plan.file) -> f.path) actual.files));
  List.iter2 (fun (a : Plan.file) (b : Plan.file) ->
    check ("source or flag differs for " ^ a.path) (a = b)) wanted.files actual.files;
  let roots (p : Plan.planned) =
    List.map (fun (r : Plan.root) -> r.directory, node_text r.candidate, List.map node_text r.packages) p.roots
    |> List.sort compare in
  check "root paths, candidates or package nodes differ" (roots wanted = roots actual);
  text (hex_key wanted) (hex_key actual)

let store f run =
  Store.create f.request.store ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
  Store.with_store f.request.store (fun store ->
    List.iter (fun (bytes, ref_) ->
      let file = f.directory / "publish" in
      write file bytes;
      check "fixture blob reference differs from its bytes" (Cas_ref.equal ref_ (Store.put_file store file)))
      [runner_bytes, runner_ref (); sidecar_bytes, sidecar_ref (); contents_bytes, contents_ref ()];
    run store)

let with_run f use =
  let work = ok (Test_work.acquire (work f)) in
  let run = ok (Test_work.prepare work) in
  (* If an assertion raises, leave the tree for diagnosis. *)
  use run;
  ok (Test_work.remove work);
  check "caller did not remove the run directory" (absent (Test_work.path work / "run"));
  Test_work.release work

let materialize f store run plan paths =
  Plan.materialize ~runner:(runner ()) f.request store run plan ~host_paths:paths

let check_materialized result paths =
  let fields = Test_run.fields result in
  text "runner/run" fields.program;
  check "the runner has arguments" (fields.arguments = []);
  check "the runner has an environment" (fields.environment = []);
  check "wrong timing or memory bound" (fields.deadline_ms = 344 && fields.memory_bytes = 987654);
  check "the runner must state its class" fields.states_class;
  check "wrong result files"
    (fields.result_files =
     ["report"; "environment-box.stderr"; "environment-box.stdout"; "environment-z.stderr"; "environment-z.stdout"]);
  let inputs = List.map (fun (i : Test_run.input) -> i.path, i.executable) fields.inputs in
  check "wrong paths or executable flags in Test_run.fields" (List.sort compare inputs = List.sort compare paths)

let rec listing base path =
  let full = base / path in
  match Unix.lstat full with
  | {st_kind = Unix.S_DIR; st_perm; _} ->
    (path, st_perm, None) ::
      List.concat_map (fun name -> listing base (path / name)) (sorted (directory_names full))
  | {st_kind = Unix.S_REG; st_perm; _} -> [path, st_perm, Some (read full)]
  | _ -> failwith ("unexpected non-regular entry " ^ full)

let compare_listing entries actual =
  let describe entries = List.map (fun (p, mode, bytes) ->
    Printf.sprintf "%04o %s %s" mode p (if Option.is_some bytes then "file" else "directory")) entries
    |> String.concat "\n" in
  let entries = List.sort compare entries and actual = List.sort compare actual in
  text (describe entries) (describe actual);
  List.iter2 (fun (path, _, expected) (_, _, actual) ->
    check ("wrong bytes for " ^ path) (expected = actual)) entries actual

let check_tree f test run host_bytes =
  let declaration = Printf.sprintf
    "{:backend \"process\" :environments [\"box\" \"z\"] :grace-ms 41 :limits {:depth 37 :memory-bytes 123456 :processor-ms 71} :namespace \"alpha.cases\" :scenario \"alpha:early\" :soft-deadline-ms 303 :test %S}\n"
    test in
  let directories mode paths = List.map (fun path -> path, mode, None) paths in
  let files = [
    "declaration.sexp", 0o644, declaration;
    "environments/box/chosen/item", 0o644, contents_bytes;
    "environments/box/installed/bin/hlab-tool", 0o545, "installed tool\n";
    "environments/box/installed/note", 0o454, "installed\000note\n";
    "environments/box/kit/data", 0o644, contents_bytes;
    "environments/box/kit/exec", 0o755, sidecar_bytes;
    "host-paths", 0o644, host_bytes;
    "modules/alpha/cases.sexp", 0o644, scenario_source;
    "modules/alpha/helper.sexp", 0o644, dependency_source;
    "modules/sexp-lang/core.sexp", 0o644, f.core;
    "modules/sexp-lang/test.sexp", 0o644, f.testing;
    "runner/run", 0o755, runner_bytes;
    "runner/sidecar", 0o644, sidecar_bytes;
  ] in
  let entries = directories 0o700
      ["in"; "in/environments"; "in/environments/box"; "in/environments/box/chosen";
       "in/environments/box/kit"; "in/modules"; "in/modules/alpha"; "in/modules/sexp-lang";
       "in/runner"; "out"; "work"]
    @ directories 0o555 ["in/environments/box/installed"; "in/environments/box/installed/bin"]
    @ List.map (fun (path, mode, bytes) -> "in/" ^ path, mode, Some bytes) files in
  let actual = listing (Test_work.run_path run) "." |> List.tl
    |> List.map (fun (path, mode, bytes) -> String.sub path 2 (String.length path - 2), mode, bytes) in
  compare_listing entries actual;
  List.map (fun (path, mode, _) -> path, mode land 0o100 <> 0) files

let successful_request f store =
  let primary_env =
    "{\"z\" [] \"box\" [" ^ file_content "chosen/item" "data" ^ " " ^ dir_content "kit"
    ^ " " ^ root_content "installed" "a-linux" ["tool:z"; "tool:a"]
    ^ " {:directory \"unused\" :target \"tool:empty\"}]}" in
  declarations f "alpha"
    [scenario ~tests:"[\"spare\"]" "unasked" "alpha.cases";
     scenario ~env:(environment [root_content "." "a-linux" ["tool:a"; "tool:z"]]) "later" "alpha.cases";
     scenario ~env:primary_env ~tests:"[\"verify-helper\" \"good\"]" "early" "alpha.cases"];
  write (source f "alpha") scenario_source;
  let helper = Filename.dirname (source f "alpha") / "helper.sexp" in
  write helper dependency_source;
  declarations f "omega" [scenario ~env:(environment
    [root_content "other" "b-linux" ["tool:a"]; root_content "base" "a-linux" ["tool:z"]]) "later" "omega.cases"];
  write (source f "omega") simple_source;
  let files = target "tool:files"
      [artifact "data" (contents_ref ()); artifact ~executable:true "exec" (sidecar_ref ())] in
  let package_a = "hit candidate dependency\n" ^ package_line "tool:a" pkg_a
    ^ package_line "tool:z" pkg_z ^ candidate_line candidate_a in
  let package_z = package_line "tool:z" pkg_z ^ candidate_line candidate_z in
  let package_b = package_line "tool:a" pkg_a ^ candidate_line candidate_b ^ "last non-record line" in
  let answers = [Report (report "alpha" [target "tool:empty" []; files; target "tool:run" (runner_exports ())]);
                 normal_report "omega"; Stream package_a; Output package_z; Output package_b] in
  let installation = Install (`Good, package_line "tool:a" pkg_a
    ^ package_line "tool:z" pkg_z ^ installed_line candidate_a) in
  let with_ignored_output = Install (`Good, "package invalid\ncandidate malformed") in
  script f (answers @ answers @ [installation; with_ignored_output]);
  mkdir (work f / "requests");
  write (work f / "requests/stale.report") "a previous request";
  let args =
    [build f "alpha" "alpha.report" ["tool:empty"; "tool:files"; "tool:run"];
     build f "omega" "omega.report" ["tool:run"];
     candidate f "a-linux" ["tool:a"; "tool:z"];
     candidate f "a-linux" ["tool:z"];
     candidate f "b-linux" ["tool:a"]] in
  let labels = ["omega:later"; "alpha:later"; "alpha:early"; "alpha:early"] in
  let call capabilities =
    let result, output, errors = capture f (fun () -> plan ~capabilities f labels) in
    let runs = planned result in
    text ("hit fixture\nhit fixture\n" ^ package_a ^ package_z ^ package_b) output;
    text "" errors;
    no_run f;
    check "reports were not left or a stale report survived"
      (sorted (directory_names (work f / "requests")) = ["alpha.report"; "omega.report"]);
    check "package work directory was not created" (Sys.is_directory (work f / "package"));
    runs in
  let runs = call ["linux-process", true] in
  commands f args;
  write (work f / "requests/stale.report") "before the second request";
  let again = call ["linux-process", false] in
  commands f (args @ args);
  let first = expected_scenario f "alpha" "early" 4
    ["box", [F.File {path = "chosen/item"; target = "tool:files"; artifact = "data"};
             F.Directory {directory = "kit"; target = "tool:files"};
             F.Root {directory = "installed"; platform = "a-linux"; packages = ["tool:a"; "tool:z"]};
             F.Directory {directory = "unused"; target = "tool:empty"}];
     "z", []] ["verify-helper"; "good"] in
  let later = expected_scenario f "alpha" "later" 3
    ["box", [F.Root {directory = "."; platform = "a-linux"; packages = ["tool:a"; "tool:z"]}]] ["good"] in
  let omega = expected_scenario f "omega" "later" 2
    ["box", [F.Root {directory = "other"; platform = "b-linux"; packages = ["tool:a"]};
             F.Root {directory = "base"; platform = "a-linux"; packages = ["tool:z"]}]] ["good"] in
  let files = [artifact_file "environments/box/chosen/item" false (contents_ref ());
               artifact_file "environments/box/kit/data" false (contents_ref ());
               artifact_file "environments/box/kit/exec" true (sidecar_ref ())] in
  let wanted =
    [expected_plan f first "verify-helper" "[\"box\" \"z\"]" files
       [root "environments/box/installed" candidate_a [pkg_a; pkg_z]];
     expected_plan f first "good" "[\"box\" \"z\"]" files
       [root "environments/box/installed" candidate_a [pkg_a; pkg_z]];
     expected_plan f later "good" "[\"box\"]" [] [root "environments/box" candidate_a [pkg_a; pkg_z]];
     expected_plan f omega "good" "[\"box\"]" []
       [root "environments/box/other" candidate_b [pkg_a]; root "environments/box/base" candidate_z [pkg_z]]] in
  List.iter2 inspect_plan wanted runs;
  List.iter2 inspect_plan wanted again;
  List.iter (fun bytes -> check "source bytes were put in the store"
    (not (Store.contains store (Store.hash_bytes bytes)))) [scenario_source; dependency_source; f.core; f.testing];
  let path = Test_work.run_path in
  let install_calls = ref [] in
  let use run edit host_paths host_bytes =
    if edit then begin
      write (source f "alpha") "this file changed after planning";
      Unix.unlink helper
    end;
    with_run f (fun directory ->
      let root_path = path directory / "in/environments/box/installed" in
      let result, output, errors = capture f (fun () ->
        materialize f store directory run host_paths) in
      let result = match result with Ok r -> r | Error (code, message) -> failwith (code ^ ": " ^ message) in
      text "" output;
      text "" errors;
      check_tree f "verify-helper" directory host_bytes |> check_materialized result;
      install_calls := !install_calls @ [install f candidate_a root_path];
      commands f (args @ args @ !install_calls))
  in
  let run = List.hd runs in
  use run false ["/one"; "/two/path"] "test-host-paths 1\n/one\000/two/path\000";
  use run true ["/different"] "test-host-paths 1\n/different\000"

let runner_callbacks f =
  two f (scenario "later" "omega.cases");
  script f [normal_report "omega"];
  let base = runner () in
  let host_paths_called = ref false in
  let runner_side : Plan.runner = {base with
    declaration = (fun d -> "; supplied by the runner\n" ^ base.declaration d);
    module_path = (fun ns -> "modules/fixture/" ^ ns ^ ".sexp");
    host_paths = (function
      | ["/plain path"] ->
        host_paths_called := true;
        "test-host-paths 1\n/plain path\000"
      | _ -> failwith "host_paths callback did not receive the supplied paths");
  } in
  let result, output, errors = capture f (fun () -> plan ~runner_side f ["omega:later"]) in
  let plan = match planned result with [plan] -> plan | _ -> failwith "expected one planned run" in
  text "hit fixture\n" output;
  text "" errors;
  let declaration = "; supplied by the runner\n" ^
    "{:backend \"process\" :environments [] :grace-ms 41 :limits {:depth 37 :memory-bytes 123456 :processor-ms 71} :namespace \"omega.cases\" :scenario \"omega:later\" :soft-deadline-ms 303 :test \"good\"}\n" in
  check "planner replaced the runner's paths or bytes" (plan.files =
    [bytes_file "declaration.sexp" declaration;
     bytes_file "modules/fixture/omega.cases.sexp" simple_source;
     bytes_file "modules/fixture/sexp-lang.core.sexp" f.core;
     bytes_file "modules/fixture/sexp-lang.test.sexp" f.testing] @ runner_files ());
  commands f [build f "omega" "omega.report" ["tool:run"]];
  no_run f;
  store f (fun handle ->
    with_run f (fun run ->
      let result = Plan.materialize ~runner:runner_side f.request handle run plan ~host_paths:["/plain path"] in
      (match result with Ok _ -> () | Error (code, message) -> failwith (code ^ ": " ^ message));
      check "host path callback was not called" !host_paths_called;
      text "test-host-paths 1\n/plain path\000" (read (Test_work.inputs run / "host-paths"));
      text declaration (read (Test_work.inputs run / "declaration.sexp"))))

let blob_path f ref_ =
  let reference = Cas_ref.text ref_ in
  let id = String.rindex reference ',' + 1 in
  f.request.store / "objects/blob" / String.sub reference (id + 3) 2
  / String.sub reference id (String.length reference - id)

let materialization_error code message = function
  | Ok _ -> failwith ("materialization accepted: expected " ^ code ^ " " ^ message)
  | Error (actual_code, actual_message) ->
    text (code ^ " " ^ message) (actual_code ^ " " ^ actual_message)

let workspace_content ?(projects = []) ?(fixtures = []) ~entries directory =
  Printf.sprintf "{:directory %S :request :workspace :projects [%s] :entries [%s] :fixtures [%s]}"
    directory (list_text projects) (list_text entries) (list_text fixtures)

let configuration_content path =
  Printf.sprintf "{:path %S :request :build-config}" path

let build_config_bytes = "build-engine-config 3\ntoolchain-root ocaml /outside/pinned/ocaml\n"
let changed_config_bytes = "build-engine-config 3\ntoolchain-root ocaml /outside/pinned/ocamL\n"

let request_fixture f contents =
  let declaration = "(ns test (:require [test.core :refer [defscenario]]))\n"
    ^ scenario ~env:(environment contents) "later" "omega.cases" in
  write (scenario_file f "omega") declaration;
  write (source f "omega") simple_source;
  write f.request.build_config build_config_bytes;
  declaration

let request_plan f =
  let result, output, errors = capture f (fun () -> plan f ["omega:later"]) in
  let result = match planned result with
    | [run] -> run
    | _ -> failwith "expected one planned run" in
  text "hit fixture\n" output;
  text "" errors;
  no_run f;
  result

let report_with_fixture () =
  Report (report "omega"
    [target "tool:files" [artifact "data" (contents_ref ())]; target "tool:run" (runner_exports ())])

let request_snapshot directory f handle =
  let into = if directory = "." then "environments/box" else "environments/box" / directory in
  let injected = if directory = "." then "system/injected/build.sexp" else directory / "system/injected/build.sexp" in
  let copy = request_fixture f
      [workspace_content directory
         ~entries:[".visible"; "bootstrap"; "empty"; "foundation"; "group-only"; "launch"; "system";
                   "toolchains.sexp"];
       file_content injected "data"; configuration_content "host/config"] in
  let workspace = f.request.workspace in
  List.iter (fun path -> mkdir (workspace / path))
    ["empty"; "bootstrap"; "bootstrap/pins"; ".visible"];
  if directory = "." then begin
    write (workspace / ".git") "gitdir: /outside/root\n";
    write (workspace / "bootstrap/.git") "gitdir: /outside/nested\n"
  end else begin
    mkdir (workspace / ".git");
    mkdir (workspace / "bootstrap/.git");
    write (workspace / ".git/must-not-copy") "git metadata";
    Unix.symlink "/not-present" (workspace / "bootstrap/.git/must-not-follow")
  end;
  write (workspace / ".visible/note") "ordinary dot directory\n";
  write (workspace / "bootstrap/pins/checksum") "fixture-pin\n";
  write (workspace / "toolchains.sexp") "fixture-catalog\n";
  write (workspace / "launch") "run\000this\n";
  Unix.chmod (workspace / "launch") 0o545;
  write (workspace / "group-only") "not executable by its owner\n";
  Unix.chmod (workspace / "group-only") 0o454;
  let source_files = [
    ".visible/note", false, "ordinary dot directory\n";
    "bootstrap/pins/checksum", false, "fixture-pin\n";
    "foundation/lexicon/build.sexp", false, build_file "lexicon" "sexp-lang";
    "foundation/lexicon/modules/core.sexp", false, f.core;
    "foundation/lexicon/modules/test.sexp", false, f.testing;
    "group-only", false, "not executable by its owner\n";
    "launch", true, "run\000this\n";
    "system/alpha/build.sexp", false, build_file "alpha" "alpha";
    "system/omega/build.sexp", false, build_file "omega" "omega";
    "system/omega/test.sexp", false, copy;
    "system/omega/tests/modules/cases.sexp", false, simple_source;
    "system/plain/build.sexp", false, build_file "plain" "plain";
    "system/vocabulary/build.sexp", false, build_file "vocabulary" "test";
    "system/vocabulary/modules/core.sexp", false, read "modules/core.sexp";
    "toolchains.sexp", false, "fixture-catalog\n";
  ] in
  let as_artifact (path, executable, bytes) =
    artifact_file (into / path) executable (Store.hash_bytes bytes) in
  let expected_files = artifact_file ("environments/box" / injected) false (contents_ref ())
    :: List.map as_artifact source_files in
  let configuration_path = "environments/box/host/config" in
  let expected = expected_plan ~given:[configuration_path, build_config_bytes] f
      (expected_scenario f "omega" "later" 2 [] ["good"]) "good" "[\"box\"]" expected_files [] in
  let configuration = bytes_file configuration_path build_config_bytes in
  let order (a : Plan.file) (b : Plan.file) = String.compare a.path b.path in
  script f [report_with_fixture ()];
  let run = request_plan f in
  check "the planned run has roots" (run.roots = []);
  let wanted_files = List.sort order (configuration :: expected.files) in
  text (list_text (List.map (fun (file : Plan.file) -> file.path) wanted_files))
    (list_text (List.map (fun (file : Plan.file) -> file.path) run.files));
  List.iter2 (fun (want : Plan.file) (actual : Plan.file) ->
    if want.path = configuration_path then
      check "the build configuration must not be executable" (not actual.executable)
    else check ("wrong reference, bytes or executable flag: " ^ want.path) (want = actual))
    wanted_files run.files;
  text (hex_key expected) (hex_key run);
  List.iter (fun (path, _, bytes) ->
    check ("workspace file not stored: " ^ path) (Store.contains handle (Store.hash_bytes bytes))) source_files;
  commands f [build f "omega" "omega.report" ["tool:files"; "tool:run"]];
  (* None of these live files may be consulted again during materialization. *)
  write (workspace / "toolchains.sexp") "new catalog";
  Unix.unlink (workspace / "bootstrap/pins/checksum");
  write (workspace / "new-source") "after planning";
  write f.request.build_config changed_config_bytes;
  with_run f (fun directory ->
    let result, output, errors = capture f (fun () -> materialize f handle directory run []) in
    let result = match result with
      | Ok result -> result
      | Error (code, message) -> failwith (code ^ ": " ^ message) in
    let files = List.map (fun (path, executable, bytes) -> into / path, executable, bytes) source_files @ [
      "declaration.sexp", false,
        "{:backend \"process\" :environments [\"box\"] :grace-ms 41 :limits {:depth 37 :memory-bytes 123456 :processor-ms 71} :namespace \"omega.cases\" :scenario \"omega:later\" :soft-deadline-ms 303 :test \"good\"}\n";
      "environments/box" / injected, false, contents_bytes;
      "environments/box/host/config", false, build_config_bytes;
      "host-paths", false, "test-host-paths 1\n";
      "modules/omega/cases.sexp", false, simple_source;
      "modules/sexp-lang/core.sexp", false, f.core;
      "modules/sexp-lang/test.sexp", false, f.testing;
      "runner/run", true, runner_bytes;
      "runner/sidecar", false, sidecar_bytes;
    ] in
    let rec parents path =
      if path = "." then ["."] else path :: parents (Filename.dirname path) in
    let dirs = "./out" :: "./work" :: List.concat_map (fun (path, _, _) ->
      parents (Filename.dirname ("./in" / path))) files
      |> List.sort_uniq String.compare in
    let entries =
      List.map (fun path -> path, 0o700, None) dirs
      @ List.map (fun (path, executable, bytes) ->
          "./in" / path, (if executable then 0o755 else 0o644), Some bytes) files in
    compare_listing entries (listing (Test_work.run_path directory) ".");
    let inputs = List.map (fun (input : Test_run.input) -> input.path, input.executable)
        (Test_run.fields result).inputs in
    check "materialized input paths or flags differ"
      (List.sort compare inputs = List.sort compare (List.map (fun (p, x, _) -> p, x) files));
    text "" output;
    text "" errors;
    commands f [build f "omega" "omega.report" ["tool:files"; "tool:run"]])

let request_key_changes () =
  List.iter (fun (name, mutate) ->
    with_fixture name (fun f ->
      ignore (request_fixture f
        [workspace_content "checkout" ~entries:["data"]; configuration_content "config"]);
      mkdir (f.request.workspace / "data");
      let payload = f.request.workspace / "data/input" in
      write payload "old bytes";
      script f [normal_report "omega"; normal_report "omega"];
      store f (fun _ ->
        let before = request_plan f in
        mutate f payload;
        let after = request_plan f in
        check "the workspace change did not change the key" (not (Test_key.equal (key_of before) (key_of after)));
        let call = build f "omega" "omega.report" ["tool:run"] in
        commands f [call; call])))
    ["workspace edit changes the run key", (fun _ path -> write path "new bytes");
     "workspace addition changes the run key", (fun f _ -> write (f.request.workspace / "data/added") "new file");
     "workspace removal changes the run key", (fun _ path -> Unix.unlink path);
     "workspace owner-execute change changes the run key", (fun _ path -> Unix.chmod path 0o744)];
  with_fixture "build configuration alone changes the run key and causes no workspace copy" (fun f ->
    ignore (request_fixture f [configuration_content "config"]);
    Unix.symlink "missing" (f.request.workspace / "a-link");
    script f (List.init 5 (fun _ -> normal_report "omega"));
    store f (fun _ ->
      let before = request_plan f in
      write f.request.build_config changed_config_bytes;
      let after = request_plan f in
      check "a changed configuration byte kept the key" (hex_key before <> hex_key after);
      let host_path = f.directory / "another build config" in
      write host_path changed_config_bytes;
      let relocated = {f with request = {f.request with build_config = host_path}} in
      text (hex_key after) (hex_key (request_plan relocated));
      let declare contents =
        declarations f "omega" [scenario ~env:(environment contents) "later" "omega.cases"] in
      declare [configuration_content "other/config"];
      let moved = request_plan f in
      check "moving the build configuration kept the key" (not (Test_key.equal (key_of after) (key_of moved)));
      declare [];
      let removed = request_plan f in
      check "removing the build configuration kept its old key"
        (not (Test_key.equal (key_of after) (key_of removed) || Test_key.equal (key_of moved) (key_of removed)));
      let call f = build f "omega" "omega.report" ["tool:run"] in
      commands f [call f; call f; call relocated; call f; call f]))

(* A workspace copy is read before the engine. A configuration without a copy
   is read at P5, with no specified order relative to the engine. *)
let reject_request_read ?project_index ?(labels = ["omega:later"]) ?(before_engine = true) f expected =
  script f [normal_report "omega"];
  let result, output, errors = capture f (fun () ->
    match project_index with
    | None -> plan f labels
    | Some index ->
      Plan.plan ~runner:(runner ()) ~capabilities:["linux-process", true] index f.request labels) in
  refusal expected result;
  if before_engine || read (log f) = "" then begin
    commands f [];
    text "" output
  end else begin
    commands f [build f "omega" "omega.report" ["tool:run"]];
    text "hit fixture\n" output
  end;
  text "" errors;
  check "planning made a run directory" (absent (work f / "run"));
  check "planning left output" (directory_names (f.directory / "out") = [])

let workspace_refusals () =
  let copy ?(entries = ["system"]) f =
    ignore (request_fixture f [workspace_content "checkout" ~entries]) in
  let refused f message = later_error f ({|environment "box": content 1: |} ^ message) in
  with_fixture "workspace refuses a trace symlink into it before publishing any blob" (fun f ->
    copy f;
    let trace_directory = f.request.workspace / "local-traces" in
    mkdir trace_directory;
    let trace = trace_directory / "selected.trace" in
    write trace "existing trace\n";
    Unix.symlink trace f.request.trace;
    Store.create f.request.store ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
    let published () =
      listing (f.request.store / "objects/blob") "." |> List.filter (fun (_, _, bytes) ->
        Option.is_some bytes) |> List.length in
    check "the fixture store already holds blobs" (published () = 0);
    script f [normal_report "omega"];
    let result, output, errors = capture f (fun () -> plan f ["omega:later"]) in
    let diagnosis = match result with
      | Ok _ -> "accepted\n"
      | Error diagnostic -> P.render diagnostic in
    text
      (later_error f ("the workspace holds --trace " ^ trace_directory ^ ", which a copy would take")
       ^ "published blobs: 0\n")
      (diagnosis ^ Printf.sprintf "published blobs: %d\n" (published ()));
    text "" output;
    text "" errors;
    commands f [];
    no_run f);
  with_fixture "workspace refuses the first special entry at the first asking scenario" (fun f ->
    copy f;
    let copy = workspace_content "checkout" ~entries:["a"] in
    let declare name = scenario ~env:(environment [copy]) name "omega.cases" in
    declarations f "omega" [declare "later"; declare "early"];
    mkdir (f.request.workspace / "a");
    Unix.mkfifo (f.request.workspace / "a/z-fifo") 0o600;
    Unix.symlink "missing" (f.request.workspace / "a/link");
    store f (fun _ ->
      reject_request_read ~labels:["omega:later"; "omega:early"] f
        (located f "omega" 3 "early"
          {|environment "box": content 1: the workspace holds a/link, which is neither a file nor a directory|})));
  with_fixture "workspace refuses a FIFO rather than opening it" (fun f ->
    copy f ~entries:["a-fifo"];
    Unix.mkfifo (f.request.workspace / "a-fifo") 0o600;
    store f (fun _ ->
      reject_request_read f
        (refused f "the workspace holds a-fifo, which is neither a file nor a directory")));
  with_fixture "workspace path is checked after prefixing its placement directory" (fun f ->
    let directory = String.concat "/" (List.init 15 (fun _ -> String.make 255 'a'))
        ^ "/" ^ String.make 160 'b' in
    check "fixture placement is 4000 bytes" (String.length directory = 4000);
    ignore (request_fixture f [workspace_content directory ~entries:["a"]]);
    write (f.request.workspace / "a") "short file";
    store f (fun _ ->
      reject_request_read f (refused f "the workspace holds a, which is no path of an environment")));
  with_fixture "workspace refuses a regular file whose name is not UTF-8" (fun f ->
    copy f ~entries:["dir"];
    mkdir (f.request.workspace / "dir");
    let name = "dir/bad-\xff" in
    write (f.request.workspace / name) "regular file\n";
    store f (fun _ ->
      reject_request_read f
        (refused f ("the workspace holds " ^ name ^ ", which is no path of an environment"))));
  List.iter (fun (option, primary) ->
    with_fixture ("workspace refuses contained --" ^ option) (fun f ->
      copy f;
      let ws = f.request.workspace in
      let at option = ws / ("local-" ^ option) in
      let index = if primary <= 1 then at "index" else f.request.index in
      let scratch = if primary <= 2 then at "scratch" else f.request.scratch in
      let trace = at "traces" / "request.trace" in
      let store_path = if primary = 0 then at "store" else f.request.store in
      mkdir (at "traces");
      if primary <= 1 then mkdir index;
      if primary <= 2 then mkdir scratch;
      let f = {f with request = {f.request with store = store_path; index; scratch; trace}} in
      let path = List.assoc option ["store", store_path; "index", index; "scratch", scratch;
                                    "trace", at "traces"] in
      store f (fun _ ->
        reject_request_read f (later_error f ("the workspace holds --" ^ option ^ " " ^ path ^
          ", which a copy would take")))))
    ["store", 0; "index", 1; "scratch", 2; "trace", 3];
  with_fixture "workspace containment follows links and includes the workspace itself" (fun f ->
    copy f;
    let alias = f.directory / "workspace alias" in
    Unix.symlink f.request.workspace alias;
    let f = {f with request = {f.request with workspace = alias; trace = f.request.workspace / "trace"}} in
    store f (fun _ ->
      reject_request_read f (later_error f
        ("the workspace holds --trace " ^ Filename.dirname f.request.trace ^ ", which a copy would take"))));
  with_fixture "workspace directory read failure names its path" (fun f ->
    copy f ~entries:["a-unreadable"];
    let path = f.request.workspace / "a-unreadable" in
    mkdir path;
    let project_index = index f in
    Unix.chmod path 0;
    Fun.protect ~finally:(fun () -> Unix.chmod path 0o700) (fun () ->
      (match Unix.openfile path [Unix.O_RDONLY] 0 with
       | exception Unix.Unix_error (Unix.EACCES, _, _) -> ()
       | fd -> Unix.close fd; failwith "fixture directory is readable");
      store f (fun _ ->
        reject_request_read ~project_index f ("error system " ^ path ^ ": Permission denied\n"))));
  with_fixture "workspace regular file open failure names its path" (fun f ->
    copy f ~entries:["001-unreadable"];
    let path = f.request.workspace / "001-unreadable" in
    write path "unreadable file\n";
    Unix.chmod path 0;
    Fun.protect ~finally:(fun () -> Unix.chmod path 0o644) (fun () ->
      (match Unix.openfile path [Unix.O_RDONLY] 0 with
       | exception Unix.Unix_error (Unix.EACCES, _, _) -> ()
       | fd -> Unix.close fd; failwith "fixture file is readable");
      store f (fun _ ->
        reject_request_read f ("error system " ^ path ^ ": Permission denied\n"))));
  with_fixture "workspace store failure relays the store diagnostic" (fun f ->
    copy f;
    Store.create f.request.store ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
    Unix.rename (f.request.store / "objects/blob") (f.directory / "original-blobs");
    (* Planning opens the damaged instance anew and relays the store's text. *)
    let message = match Store.with_store f.request.store (fun _ -> ()) with
      | () -> failwith "fixture store still opens"
      | exception Store.Error (code, message) ->
        check "wrong fixture store status" (code = Store.err_io);
        message in
    reject_request_read f ("error store " ^ message ^ "\n"));
  with_fixture "missing request build config names the file that could not be read" (fun f ->
    ignore (request_fixture f [configuration_content "config"]);
    Unix.unlink f.request.build_config;
    reject_request_read ~before_engine:false f
      ("error system " ^ f.request.build_config ^ ": No such file or directory\n"))

let request_collisions () =
  List.iter (fun (name, contents, message) ->
    with_fixture name (fun f ->
      ignore (request_fixture f contents);
      mkdir (f.request.workspace / "dir");
      write (f.request.workspace / "dir/file") "workspace source";
      script f [report_with_fixture ()];
      store f (fun _ ->
        reject ~stdout:"hit fixture\n" f ["omega:later"] (later_error f message)
          [build f "omega" "omega.report" ["tool:files"; "tool:run"]])))
    ["workspace file cannot be placed twice",
       [workspace_content "copy" ~entries:["dir"]; file_content "copy/dir/file" "data"],
       {|environment "box": "copy/dir/file" is placed twice|};
     "workspace directory needed by a file cannot itself be a file",
       [workspace_content "copy" ~entries:["dir"]; file_content "copy/dir" "data"],
       {|environment "box": "copy/dir" is both a file and a directory|};
     "build configuration cannot be placed twice",
       [configuration_content "config"; file_content "config" "data"],
       {|environment "box": "config" is placed twice|};
     "build configuration cannot also be a directory",
       [configuration_content "config"; file_content "config/note" "data"],
       {|environment "box": "config" is both a file and a directory|}]

let store_refusals () =
  List.iter (fun (name, damage, status, code, suffix) ->
    with_fixture name (fun f ->
      two f (scenario "later" "omega.cases");
      let ref_ = contents_ref () in
      let exports = [artifact ~kind:"\001" ~executable:true "run" ref_] in
      script f [normal_report "alpha"; Report (report "omega" [target "tool:run" exports])];
      store f (fun store ->
        let result, output, errors = capture f (fun () -> plan f later_labels) in
        let run = match planned result with
          | [first; later] ->
            text "alpha:early" first.scenario.label;
            text "omega:later" later.scenario.label;
            later
          | _ -> failwith "expected two planned runs" in
        text "hit fixture\nhit fixture\n" output;
        text "" errors;
        no_run f;
        let object_path = blob_path f ref_ in
        check "runner blob was missing before damage" (Store.contains store ref_);
        damage f object_path;
        (* The store promises the ending, and planning must relay its whole message. *)
        let message = match Store.materialize store ref_ (f.directory / "probe") true with
          | () -> failwith "damaged store fixture still materializes"
          | exception Store.Error (actual, message) ->
            check "wrong store fixture error code" (actual = status);
            Option.iter (fun suffix ->
              check ("unexpected store fixture error: " ^ message)
                (String.ends_with ~suffix:(suffix ^ Cas_ref.text ref_) message)) suffix;
            message in
        with_run f (fun directory ->
          let result, output, errors = capture f (fun () -> materialize f store directory run []) in
          materialization_error code message result;
          text "" output;
          text "" errors;
          commands f (two_builds f)))))
    ["materialize missing artifact after planning", (fun _ path -> Unix.unlink path),
       Store.err_missing, "store", Some "missing ";
     "materialize corrupt artifact after planning", (fun _ path ->
        let contents = read path in
        let i = String.length contents - 1 in
        Unix.chmod path 0o600;
        write path (String.sub contents 0 i ^ "!")),
       Store.err_corrupt, "store-corrupt", Some "corrupt ";
     "materialize another store failure", (fun f _ ->
        Unix.rename (f.request.store / "objects/blob") (f.directory / "original-blobs")),
       Store.err_io, "store", None]

let install_refusals () =
  let plan f =
    let scenario = expected_scenario f "omega" "later" 2
      ["box", [F.Root {directory = "base"; platform = "a-linux"; packages = ["tool:a"]}]] ["good"] in
    expected_plan f scenario "good" "[\"box\"]" [] [root "environments/box/base" candidate_a [pkg_a]] in
  List.iter (fun (name, answer, code, message, stderr) ->
    with_fixture name (fun f ->
      store f (fun store ->
        if Option.is_none answer then Unix.unlink f.request.hlab_package;
        script f (Option.to_list answer);
        with_run f (fun directory ->
          let root = Test_work.inputs directory / "environments/box/base" in
          let result, output, errors = capture f (fun () -> materialize f store directory (plan f) []) in
          materialization_error code (message f root) result;
          text "" output;
          text stderr errors;
          commands f (if Option.is_none answer then [] else [install f candidate_a root])))))
    ["materialize install cannot start", None, "package",
       (fun f _ -> "cannot run " ^ f.request.hlab_package ^ ": No such file or directory"), "";
     "materialize install exits", Some (Exit (7, "error package cannot install fixture\n")), "package",
       (fun _ _ -> "hlab-package install exited with status 7"), "error package cannot install fixture\n";
     "materialize install is killed", Some Signal, "package",
       (fun _ _ -> "hlab-package install was killed by signal 15"), "";
     "materialize install reports success but does not make the root",
       Some (Output (installed_line candidate_a)), "system",
       (fun _ root -> root ^ ": No such file or directory"), "";
     "materialize rejects a non-file in an installed root",
       Some (Install (`Link, package_line "tool:a" pkg_a ^ installed_line candidate_a)), "package",
       (fun _ root -> root ^ " holds bin/unexpected, which is neither a file nor a directory"), "";
     "materialize refuses a root input path beyond 4089 bytes",
       Some (Install (`Long_path, package_line "tool:a" pkg_a ^ installed_line candidate_a)), "test",
       (fun _ _ ->
         let path = "environments/box/base/" ^ String.concat "/" long_directories ^ "/leaf" in
         Printf.sprintf "omega:later good: invalid input path %S" path), ""];
  with_fixture "materialize an empty installed root without a file input" (fun f ->
    store f (fun store ->
      script f [Install (`Empty, package_line "tool:a" pkg_a ^ installed_line candidate_a)];
      with_run f (fun directory ->
        let root = Test_work.inputs directory / "environments/box/base" in
        let planned = plan f in
        let result, output, errors = capture f (fun () -> materialize f store directory planned []) in
        let result = match result with Ok r -> r | Error (code, message) -> failwith (code ^ ": " ^ message) in
        let paths = List.map (fun (i : Test_run.input) -> i.path) (Test_run.fields result).inputs in
        check "wrong inputs for a run with an installed empty root"
          (sorted paths = sorted ("host-paths" :: List.map (fun (file : Plan.file) -> file.path) planned.files));
        check "the installed root is not empty" (directory_names root = []);
        text "" output;
        text "" errors;
        commands f [install f candidate_a root])));
  with_fixture "materialize system failure" (fun f ->
    store f (fun store ->
      let long_name = String.make 256 'a' in
      let run = plan f in
      let run = {run with files = bytes_file long_name "bytes" :: run.files; roots = []} in
      with_run f (fun directory ->
        let result, output, errors = capture f (fun () -> materialize f store directory run []) in
        materialization_error "system" (Test_work.inputs directory / long_name ^ ": File name too long") result;
        text "" output;
        text "" errors;
        commands f [])))

(* [docs/test-files.md], "A test file needs no build file"; [docs/planning.md], "Asking the
   build engine". [directory] is relative to the workspace: [LAYER/NAME] or [NAME]. *)
let rec make_directories path =
  if absent path then (make_directories (Filename.dirname path); mkdir path)

let put f path bytes =
  let path = f.request.workspace / path in
  make_directories (Filename.dirname path);
  write path bytes

let toolchains_content = {|{:directory "checkout" :request :toolchains}|}

let named_content_inputs f =
  let fixture = "system/omega/fixtures/sample" in
  let selected = ["selected/nested/file"; fixture; "toolchains.sexp";
                  "bootstrap/pins/first/MANIFEST.sha256"; "bootstrap/pins/second/MANIFEST.sha256"] in
  List.iter (fun path -> put f path path)
    (selected @ ["beside"; "system/omega/fixtures/other"; "bootstrap/tools/seed";
                 "bootstrap/pins/first/source.url"]);
  ignore (request_fixture f
    [workspace_content "checkout" ~entries:["selected"] ~fixtures:["sample"]; toolchains_content]);
  store f (fun _ ->
    script f [normal_report "omega"];
    let run = request_plan f in
    let expected = sorted
      (List.map (fun path -> "environments/box/checkout" / path) selected
       @ ["declaration.sexp"; "modules/omega/cases.sexp"; "modules/sexp-lang/core.sexp";
          "modules/sexp-lang/test.sexp"; "runner/run"; "runner/sidecar"]) in
    text (list_text expected) (list_text (List.map (fun (file : Plan.file) -> file.path) run.files)))

let content_refusals () =
  let copy ?(fixtures = []) entries = workspace_content ~entries ~fixtures "checkout" in
  let fixture = copy ~fixtures:["sample"] [] in
  let fixtures = "system/omega/fixtures" in
  let put_fixture f = put f (fixtures / "sample") "sample" in
  let move_omega f =
    Unix.rename (f.request.workspace / "system/omega") (f.directory / "moved") in
  let link f path = Unix.symlink "missing" (f.request.workspace / path) in
  let catalog f = put f "toolchains.sexp" "catalog" in
  let overlap = copy ~fixtures:["sample"] ["system"] in
  let bad_name = "data/bad-\xff" in
  let special path = "the workspace holds " ^ path ^ ", which is neither a file nor a directory" in
  let not_regular path = "the workspace holds " ^ path ^ ", which is not a regular file" in
  let bad_vector key = key ^ ": expected a vector of names, each once" in
  let planning ?(prepare = ignore) ?(after_load = ignore) ?(number = 1) name contents message =
    name, contents, prepare, after_load, (fun f ->
      later_error f (Printf.sprintf "environment \"box\": content %d: %s" number message)) in
  let invalid name fields message =
    let content = "{:directory \"checkout\" :request :workspace " ^ fields ^ "}" in
    name, [content], ignore, ignore, (fun f ->
      let file = scenario_file f "omega" in
      "error evaluation-invalid " ^ at file 2 14
      ^ ": scenario later: field :environments: environment \"box\": content 1: " ^ message
      ^ "\n  evaluating " ^ file ^ "\n") in
  let rows = [
    planning ~after_load:(fun f ->
        Unix.rename (f.request.workspace / "system/plain") (f.directory / "moved"))
      "indexed project disappeared"
      [workspace_content ~projects:["plain"] ~entries:["absent"] "checkout"]
      "the workspace has no directory system/plain";
    planning ~after_load:(fun f ->
        let project = f.request.workspace / "system/plain" in
        let moved = f.directory / "moved" in
        Unix.rename project moved;
        Unix.symlink moved project)
      "indexed project is a link"
      [workspace_content ~projects:["plain"] ~entries:[] "checkout"] (special "system/plain");
    planning "absent root entry, before a missing fixture directory"
      [copy ~fixtures:["sample"] ["z-absent"; "a-absent"]]
      {|the root of the workspace has no entry "z-absent"|};
    planning ~after_load:move_omega "test-file directory disappeared" [fixture]
      "the workspace has no directory system/omega";
    planning "absent fixtures directory" [fixture] "system/omega has no fixtures directory";
    planning ~prepare:(fun f -> put f fixtures "file") "fixtures is a file" [fixture]
      "system/omega/fixtures is not a directory";
    planning ~prepare:(fun f -> link f fixtures) "fixtures is a link" [fixture]
      "system/omega/fixtures is not a directory";
    planning ~prepare:(fun f -> mkdir (f.request.workspace / fixtures))
      "absent name in fixtures" [fixture] {|system/omega/fixtures has no entry "sample"|};
    planning ~after_load:(fun f ->
        move_omega f;
        Unix.symlink (f.directory / "moved") (f.request.workspace / "system/omega"))
      "link before fixtures" [fixture] "system/omega is not a directory";
    planning ~prepare:(fun f -> link f "named-link") "named link"
      [copy ["named-link"]] (special "named-link");
    planning ~prepare:(fun f -> Unix.mkfifo (f.request.workspace / "named-pipe") 0o600)
      "named FIFO" [copy ["named-pipe"]] (special "named-pipe");
    planning ~prepare:put_fixture ~number:2 "all lookups precede overlaps"
      [overlap; copy ["absent"]] {|the root of the workspace has no entry "absent"|};
    planning ~prepare:(fun f -> put_fixture f; link f "system/omega/special")
      "fixture overlap precedes nested kind checks" [overlap]
      {|"sample" lies in "system", which the content names too|};
    planning "project inside a named entry"
      [workspace_content ~projects:["plain"] ~entries:["system"] "checkout"]
      {|"plain" lies in "system", which the content names too|};
    planning ~prepare:(fun f ->
        put f bad_name "file";
        mkdir (f.request.workspace / "specials");
        link f "specials/link") ~number:2
      "all nested kind checks precede path checks"
      [copy ["data"]; copy ["specials"]] (special "specials/link");
    planning ~prepare:(fun f -> put f bad_name "file") "unusable environment path"
      [copy ["data"]] ("the workspace holds " ^ bad_name ^ ", which is no path of an environment");
    invalid "missing list" ":projects [] :entries []"
      "expected :path, :target and :artifact; or :directory and :target; \
       or :directory, :packages and :platform; or :directory, :request, :projects, :entries and \
       :fixtures; or :directory and :request; or :path and :request";
    invalid "wrong list types, in list order" ":fixtures {} :entries {} :projects {}"
      (bad_vector ":projects");
    invalid "entry named twice" {|:projects [] :entries ["data" "data"] :fixtures []|}
      (bad_vector ":entries");
    invalid "empty copy" ":projects [] :entries [] :fixtures []"
      "a copy of the workspace names nothing";
    planning "absent catalog before absent pin directories" [toolchains_content]
      "the workspace has no toolchains.sexp";
    planning ~prepare:(fun f -> link f "toolchains.sexp") "catalog is a link" [toolchains_content]
      (not_regular "toolchains.sexp");
    planning ~prepare:catalog "absent pins hierarchy" [toolchains_content]
      "the workspace has no directory bootstrap/pins";
    planning ~prepare:(fun f -> catalog f; put f "bootstrap/pins" "file")
      "pins is a file" [toolchains_content] "bootstrap/pins is not a directory";
    planning ~prepare:(fun f ->
        catalog f;
        make_directories (f.request.workspace / "bootstrap/pins/pin");
        link f "bootstrap/pins/pin/MANIFEST.sha256")
      "pin manifest is a link" [toolchains_content]
      (not_regular "bootstrap/pins/pin/MANIFEST.sha256");
  ] in
  test "workspace and toolchains contents give only named inputs or a located refusal" (fun () ->
    let failures = List.filter_map (fun (name, contents, prepare, after_load, expected) ->
      match temporary "content-refusal-" (fun directory ->
        let f = setup directory in
        ignore (request_fixture f contents);
        prepare f;
        script f [normal_report "omega"];
        let base = runner () in
        (* Move an indexed directory only after its scenario and namespace have been read. *)
        let runner_side = {base with module_path = (fun ns ->
          if ns = "omega.cases" then after_load f;
          base.module_path ns)} in
        let result, _, _ = capture f (fun () -> plan ~runner_side f ["omega:later"]) in
        refusal (expected f) result) with
      | () -> None
      | exception Failure message -> Some (name ^ ": " ^ message)) rows in
    temporary "named-content-" (fun directory -> named_content_inputs (setup directory));
    if failures <> [] then failwith (String.concat "\n" failures))

let test_file_of f directory = f.request.workspace / directory / "test.sexp"

let without_build_file ?(requires = "") ?namespace f directory forms =
  let name = Filename.basename directory in
  let namespace = Option.value namespace ~default:(name ^ ".cases") in
  put f (directory / "test.sexp")
    ("(ns test (:require [test.core :refer [defscenario]]" ^ requires ^ "))\n"
     ^ String.concat "" (List.map (fun form -> form namespace) forms));
  put f (directory / "tests/modules/cases.sexp") (standard_module (name ^ ".cases"))

let later_scenario ?env ?runner namespace = scenario ?env ?runner "later" namespace

let outside f name report labels =
  List.map (function "--system-consumer" -> "--outside-consumer" | argument -> argument)
    (build f name report labels)

let outside_build f name = outside f name (name ^ ".report") ["tool:run"]

let planned_labels f labels reports calls =
  script f (List.map normal_report reports);
  let result, output, errors = capture f (fun () -> plan f labels) in
  let runs = planned result in
  text (String.concat "" (List.map (fun _ -> "hit fixture\n") reports)) output;
  text "" errors;
  commands f calls;
  no_run f;
  runs

let one_run = function [(run : Plan.planned)] -> run | _ -> failwith "expected one planned run"

let file_at path (run : Plan.planned) =
  match List.find_opt (fun (file : Plan.file) -> file.path = path) run.files with
  | Some file -> file
  | None -> failwith ("the run does not take in " ^ path ^ ": "
      ^ list_text (List.map (fun (file : Plan.file) -> file.path) run.files))

let found_without_build_file f directory =
  let name = Filename.basename directory and label = Filename.basename directory ^ ":later" in
  without_build_file f directory [later_scenario];
  let run = one_run (planned_labels f [label] [name] [outside_build f name]) in
  text label run.scenario.label;
  text (name ^ ".cases") run.scenario.namespace;
  check "the scenario is not located in its test file"
    (run.scenario.defined_at = site (test_file_of f directory) 2 14);
  check "wrong namespace bytes"
    (file_at ("modules/" ^ name ^ "/cases.sexp") run
     = bytes_file ("modules/" ^ name ^ "/cases.sexp") (standard_module (name ^ ".cases")))

let refused_starting f label start last =
  let result, output, errors = capture f (fun () -> plan f [label]) in
  (match result with
   | Ok _ -> failwith ("accepted: expected " ^ start)
   | Error diagnostic ->
     let rendered = P.render diagnostic in
     check (Printf.sprintf "expected a start %S and an end %S, got %S" start last rendered)
       (String.starts_with ~prefix:start rendered && String.ends_with ~suffix:last rendered));
  text "" output;
  text "" errors;
  commands f [];
  no_run f

let library f layer project product export =
  put f (layer / project / "build.sexp") (build_file project product);
  put f (layer / project / "modules/api.sexp") (Printf.sprintf "(ns %s.api %s)\n" product export)

let requiring namespace required =
  Printf.sprintf "(ns %s\n  (:require [%s] [sexp-lang.test :refer [deftest]]))\n(deftest good [] nil)\n"
    namespace required

(* The scenario namespace of [directory] requires [required], which is refused. *)
let refused_require f directory required reason =
  let name = Filename.basename directory in
  without_build_file f directory [later_scenario];
  put f (directory / "tests/modules/cases.sexp") (requiring (name ^ ".cases") required);
  refused_starting f (name ^ ":later")
    ("error evaluation-load " ^ at (f.request.workspace / directory / "tests/modules/cases.sexp") 2 13
     ^ ": namespace " ^ required ^ " cannot be required from " ^ name ^ ".cases: " ^ reason ^ "\n")
    ("\n  loading " ^ name ^ ".cases for the scenario " ^ name ^ ":later\n")

let without_build_files () =
  List.iter (fun (name, directory) ->
    with_fixture name (fun f -> found_without_build_file f directory))
    ["a test file without a build file is found under a layer", "system/lone";
     "a test file without a build file is found under the lowest layer", "foundation/lone";
     "a test file without a build file is found at the root of the workspace", "bootstrap"];
  with_fixture "NAME.a.b is tests/modules/a/b.sexp of a directory without a build file" (fun f ->
    let source = standard_module "bootstrap.a.b" in
    without_build_file ~namespace:"bootstrap.a.b" f "bootstrap" [later_scenario];
    put f "bootstrap/tests/modules/a/b.sexp" source;
    let run = one_run (planned_labels f ["bootstrap:later"] ["bootstrap"] [outside_build f "bootstrap"]) in
    check "wrong namespace bytes"
      (file_at "modules/bootstrap/a/b.sexp" run = bytes_file "modules/bootstrap/a/b.sexp" source));
  with_fixture "a directory without a build file has no namespace under modules" (fun f ->
    without_build_file f "bootstrap" [later_scenario];
    Unix.unlink (f.request.workspace / "bootstrap/tests/modules/cases.sexp");
    put f "bootstrap/modules/cases.sexp" (standard_module "bootstrap.cases");
    refused_starting f "bootstrap:later"
      ("error evaluation-load " ^ at (test_file_of f "bootstrap") 2 14
       ^ ": namespace bootstrap.cases cannot be found: bootstrap has no tests/modules/cases.sexp\n")
      "\n  loading bootstrap.cases for the scenario bootstrap:later\n");
  with_fixture "a directory without a build file requires its own and public namespaces" (fun f ->
    library f "system" "api" "api" "{:export :public}";
    without_build_file f "bootstrap" [later_scenario];
    put f "bootstrap/tests/modules/cases.sexp"
      "(ns bootstrap.cases\n  (:require [bootstrap.helper] [api.api] [sexp-lang.test :refer [deftest]]))\n(deftest good [] nil)\n";
    put f "bootstrap/tests/modules/helper.sexp" "(ns bootstrap.helper)\n";
    let run = one_run (planned_labels f ["bootstrap:later"] ["bootstrap"] [outside_build f "bootstrap"]) in
    ignore (file_at "modules/bootstrap/helper.sexp" run);
    ignore (file_at "modules/api/api.sexp" run));
  with_fixture "a namespace of a directory without a build file is private to it" (fun f ->
    without_build_file f "bootstrap" [later_scenario];
    put f "bootstrap/tests/modules/helper.sexp" "(ns bootstrap.helper)\n";
    two f (scenario "later" "omega.cases");
    put f "system/omega/tests/modules/cases.sexp" (requiring "omega.cases" "bootstrap.helper");
    refused_starting f "omega:later"
      ("error evaluation-load " ^ at (source f "omega") 2 13
       ^ ": namespace bootstrap.helper cannot be found: no project of product bootstrap\n")
      "\n  loading omega.cases for the scenario omega:later\n");
  with_fixture "a namespace of a directory without a build file states no export" (fun f ->
    without_build_file f "bootstrap" [later_scenario];
    put f "bootstrap/tests/modules/cases.sexp"
      "(ns bootstrap.cases {:export :public} (:require [sexp-lang.test :refer [deftest]]))\n(deftest good [] nil)\n";
    reject f ["bootstrap:later"]
      ("error test " ^ at (f.request.workspace / "bootstrap/tests/modules/cases.sexp") 1 1
       ^ ": bootstrap.cases is under tests/modules and states an :export\n") []);
  with_fixture "the tests of a directory without a build file are each held" (fun f ->
    without_build_file f "bootstrap" [later_scenario];
    put f "bootstrap/tests/modules/cases.sexp"
      (standard_module "bootstrap.cases" ^ "(deftest stray [] nil)\n");
    reject f ["bootstrap:later"]
      ("error test " ^ at (f.request.workspace / "bootstrap/tests/modules/cases.sexp") 3 10
       ^ ": bootstrap.cases/stray is a test that no scenario of bootstrap holds\n") []);
  List.iter (fun (name, directory) ->
    with_fixture name (fun f ->
      library f "infrastructure" "service" "service" "{:export :public}";
      refused_require f directory "service.api"
        ("service.api is in layer infrastructure, above what directory "
         ^ Filename.basename directory ^ " may require")))
    ["a directory without a build file requires no higher layer from the root", "bootstrap";
     "a directory without a build file requires no higher layer from foundation", "foundation/lone";
     "a directory without a build file under a layer does not require that layer", "infrastructure/lone";
     "a directory without a build file under a higher layer does not reach it", "applications/lone"];
  with_fixture "a directory without a build file requires no hidden namespace" (fun f ->
    library f "system" "api" "api" "";
    refused_require f "bootstrap" "api.api" "api.api is private to project api");
  with_fixture "a directory without a build file requires no product namespace" (fun f ->
    library f "system" "api" "api" "{:export :product}";
    refused_require f "bootstrap" "api.api" "api.api has product visibility (api)");
  with_fixture "the test file of a directory without a build file requires a public namespace" (fun f ->
    library f "system" "api" "api" "{:export :public}";
    without_build_file ~requires:" [api.api]" f "bootstrap" [later_scenario];
    ignore (one_run (planned_labels f ["bootstrap:later"] ["bootstrap"] [outside_build f "bootstrap"])));
  List.iter (fun (name, directory, layer, export, reason) ->
    with_fixture name (fun f ->
      library f layer "api" "api" export;
      without_build_file ~requires:" [api.api]" f directory [later_scenario];
      let file = test_file_of f directory in
      refused_starting f (Filename.basename directory ^ ":later")
        ("error evaluation-load " ^ file ^ ":1:53: namespace api.api cannot be required from test: " ^ reason ^ "\n")
        ("\n  evaluating " ^ file ^ "\n")))
    ["the test file of a directory without a build file requires no higher layer",
       "infrastructure/lone", "infrastructure", "{:export :public}",
       "api.api is in layer infrastructure, above what directory lone may require";
     "the test file of a directory without a build file requires no hidden namespace",
       "bootstrap", "system", "", "api.api is private to project api";
     "the test file of a directory without a build file requires no product namespace",
       "bootstrap", "system", "{:export :product}", "api.api has product visibility (api)"];
  with_fixture "a scenario of a directory without a build file names targets for an outside consumer" (fun f ->
    without_build_file f "bootstrap"
      [fun namespace -> later_scenario ~env:(environment [file_content "data" "data"]) namespace];
    script f [Report (report "bootstrap"
      [target "tool:files" [artifact "data" (contents_ref ())]; target "tool:run" (runner_exports ())])];
    let result, output, errors = capture f (fun () -> plan f ["bootstrap:later"]) in
    let run = one_run (planned result) in
    text "hit fixture\n" output;
    text "" errors;
    check "wrong placed artifact"
      (file_at "environments/box/data" run
       = artifact_file "environments/box/data" false (contents_ref ()));
    commands f [outside f "bootstrap" "bootstrap.report" ["tool:files"; "tool:run"]];
    no_run f);
  with_fixture "a scenario of a directory without a build file places the two contents of the request" (fun f ->
    let env = environment [workspace_content "repo" ~entries:["bootstrap"]; configuration_content "config"] in
    without_build_file f "bootstrap" [fun namespace -> later_scenario ~env namespace];
    put f "bootstrap/tests/fixtures/note" "a fixture of the bootstrap\n";
    write f.request.build_config build_config_bytes;
    let declared = read (test_file_of f "bootstrap") in
    store f (fun _ ->
      let run = one_run (planned_labels f ["bootstrap:later"] ["bootstrap"] [outside_build f "bootstrap"]) in
      List.iter (fun (path, bytes) ->
        let path = "environments/box/repo/bootstrap/" ^ path in
        check ("wrong copy of " ^ path)
          (file_at path run = artifact_file path false (Store.hash_bytes bytes)))
        ["test.sexp", declared; "tests/fixtures/note", "a fixture of the bootstrap\n"];
      check "wrong build configuration"
        (file_at "environments/box/config" run = bytes_file "environments/box/config" build_config_bytes)));
  with_fixture "a directory without a build file is asked for in the order of names" (fun f ->
    two f (scenario "later" "omega.cases");
    without_build_file f "bootstrap" [later_scenario];
    let runs = planned_labels f ["omega:later"; "bootstrap:later"; "alpha:early"]
        ["alpha"; "bootstrap"; "omega"]
        [build f "alpha" "alpha.report" ["tool:run"]; outside_build f "bootstrap";
         build f "omega" "omega.report" ["tool:run"]] in
    text (list_text ["alpha:early"; "bootstrap:later"; "omega:later"])
      (list_text (List.map (fun (run : Plan.planned) -> run.scenario.label) runs)));
  with_fixture "a refusal for a directory without a build file is located by retries" (fun f ->
    without_build_file f "bootstrap"
      [(fun namespace -> scenario "early" namespace);
       fun namespace -> later_scenario ~runner:"tool:unknown" namespace];
    let stderr = "error graph consumer bootstrap: unknown target tool:unknown\n" in
    script f [Exit (1, stderr); normal_report "bootstrap"; Exit (1, stderr)];
    reject ~stdout:"hit fixture\n" ~stderr:(stderr ^ stderr) f ["bootstrap:later"; "bootstrap:early"]
      ("error test " ^ at (test_file_of f "bootstrap") 3 14
       ^ ": scenario later: hlab-build refused its labels or could not build them\n")
      [outside f "bootstrap" "bootstrap.report" ["tool:run"; "tool:unknown"];
       outside f "bootstrap" "bootstrap.early.report" ["tool:run"];
       outside f "bootstrap" "bootstrap.later.report" ["tool:unknown"]]);
  with_fixture "a missing module of a directory without a build file names the directory" (fun f ->
    without_build_file f "system/lone" [later_scenario];
    put f "system/lone/tests/modules/cases.sexp" (requiring "lone.cases" "lone.a.b");
    refused_starting f "lone:later"
      ("error evaluation-load " ^ at (f.request.workspace / "system/lone/tests/modules/cases.sexp") 2 13
       ^ ": namespace lone.a.b cannot be found: lone has no tests/modules/a/b.sexp\n")
      "\n  loading lone.cases for the scenario lone:later\n");
  List.iter (fun (name, directory) ->
    with_fixture name (fun f ->
      let base = Filename.basename directory in
      let env = environment [root_content "base" "a-linux" ["tool:z"; "tool:a"]] in
      without_build_file f directory [fun namespace -> later_scenario ~env namespace];
      script f [normal_report base; Output first_candidate];
      let result, output, errors = capture f (fun () -> plan f [base ^ ":later"]) in
      let run = one_run (planned result) in
      text ("hit fixture\n" ^ first_candidate) output;
      text "" errors;
      check "wrong planned root"
        (run.roots = [{Plan.directory = "environments/box/base"; candidate = candidate_a; packages = [pkg_a]}]);
      (* The whole argument vector: no option names a consumer. *)
      commands f [outside_build f base; candidate f "a-linux" ["tool:a"; "tool:z"]];
      no_run f))
    ["a test file without a build file at the root names packages", "bootstrap";
     "a test file without a build file under a layer names packages", "system/lone"];
  with_fixture "a test file without a build file that names a package names public targets only" (fun f ->
    let env = environment [root_content "base" "a-linux" ["tool:a"]] in
    without_build_file f "bootstrap"
      [fun namespace -> later_scenario ~env ~runner:"tool:private" namespace];
    let stderr = "error graph outside consumer bootstrap: dependency tool:private is not exported\n" in
    script f [Exit (1, stderr)];
    reject ~stderr f ["bootstrap:later"]
      ("error test " ^ at (test_file_of f "bootstrap") 2 14
       ^ ": scenario later: hlab-build refused its labels or could not build them\n")
      [outside f "bootstrap" "bootstrap.report" ["tool:private"]]);
  with_fixture "a test file of a foundation project is asked for as a file of the system" (fun f ->
    put f "foundation/leaf/build.sexp" (build_file "leaf" "leaf");
    put f "foundation/leaf/test.sexp"
      ("(ns test (:require [test.core :refer [defscenario]]))\n" ^ scenario "later" "leaf.cases");
    put f "foundation/leaf/tests/modules/cases.sexp" (standard_module "leaf.cases");
    ignore (one_run (planned_labels f ["leaf:later"] ["leaf"]
      [build f "leaf" "leaf.report" ["tool:run"]])));
  List.iter (fun (name, directory, label) ->
    with_fixture name (fun f ->
      without_build_file ~namespace:"elsewhere.cases" f directory [later_scenario];
      reject f [label]
        ("error test unknown project " ^ List.hd (String.split_on_char ':' label) ^ " in " ^ label ^ "\n") []))
    ["no test file is looked for at the root of the workspace", ".", "workspace:later";
     "no test file is looked for in a layer itself", "system", "system:later";
     "no test file is looked for below a directory of a layer", "system/lone/nested", "nested:later";
     "no test file is looked for below a directory of the root", "outer/nested", "nested:later"]

(* A tracer can fail the read of this identifiable regular file after its open.
   The caller provides and owns the empty fixture directory. *)
let workspace_read_driver directory =
  check "the driver needs an absolute, empty directory"
    (not (Filename.is_relative directory) && directory_names directory = []);
  let f = setup directory in
  ignore (request_fixture f [workspace_content "checkout" ~entries:["000-readable"]]);
  write (f.request.workspace / "000-readable") "workspace read fault marker\n";
  Store.create f.request.store ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
  script f [normal_report "omega"];
  match plan f ["omega:later"] with
  | Ok [_] -> ()
  | Ok _ -> failwith "expected one planned run"
  | Error diagnostic ->
    prerr_string (P.render diagnostic);
    exit 1

let () =
  match Filename.basename Sys.argv.(0), Array.to_list Sys.argv with
  | ("hlab-build" | "hlab-package"), _ -> helper ()
  | _, [_; ("--candidate-read-baseline" | "--candidate-read-error" as mode)] ->
    let injected = mode = "--candidate-read-error" in
    with_fixture "P6 candidate read error precedes nonzero exit" (package_read_fault ~injected);
    finish ()
  | _, [_; "--workspace-read"; directory] -> workspace_read_driver directory
  | _, [_] ->
    (* An accidentally inherited environment must be observable inside a helper. *)
    Unix.putenv "PLAN_FIXTURE_AMBIENT" "must not reach tools";
    ignore (Unix.umask 0o022);
    finding_and_backend ();
    namespace_checks ();
    build_refusals ();
    artifact_checks ();
    package_refusals ();
    with_fixture "P7 ordered planned fields and whole materialized run, including edited sources and host paths"
      (fun f -> store f (successful_request f));
    with_fixture "P7 paths and bytes come from the runner's callbacks" runner_callbacks;
    with_fixture "request files in a named workspace copy and whole materialization"
      (fun f -> store f (request_snapshot "checkout" f));
    with_fixture "request files in a workspace at dot and whole materialization"
      (fun f -> store f (request_snapshot "." f));
    request_key_changes ();
    workspace_refusals ();
    content_refusals ();
    request_collisions ();
    store_refusals ();
    install_refusals ();
    without_build_files ();
    finish ()
  | _ -> failwith "unexpected planning test arguments"
