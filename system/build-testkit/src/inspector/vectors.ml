(* The known-answer table of the build engine, encoded a second time: the layouts are those of
   system/build-engine/docs/formats.md, the arguments and the paths of a compilation those of
   execution.md, "Rust operations", and the declarations below those of the fixture's build
   file, catalog and configuration, which are not read. *)

open Action

(* What the fixture declares. *)

let platform = "x86_64-unknown-linux-gnu"
let scratch_root = "/homelab-action-vector-scratch"
let environment = [ ("PATH", "/nonexistent/bin"); ("LC_ALL", "C") ]

type crate_type = Rlib | Staticlib | Bin of string | Test

type target = { label : string; crate : string; crate_type : crate_type; edition : string;
                optimize : string; flags : string list; root : string; sources : string list;
                links : target list }

let lib =
  { label = "vectors:lib"; crate = "vec_lib"; crate_type = Rlib; edition = "2024";
    optimize = "2"; flags = [ "-Cdebuginfo=0" ]; root = "lib.rs"; sources = [ "lib.rs" ];
    links = [] }

let stat =
  { label = "vectors:stat"; crate = "vec_stat"; crate_type = Staticlib; edition = "2024";
    optimize = "s"; flags = [ "-Cpanic=abort"; "-Ccodegen-units=1" ]; root = "stat.rs";
    sources = [ "stat.rs"; "data/b.txt"; "data/deep/c.rs" ]; links = [ lib ] }

let native =
  { label = "vectors:native"; crate = "vec_z_native"; crate_type = Staticlib; edition = "2024";
    optimize = "0"; flags = []; root = "stat.rs"; sources = [ "stat.rs" ]; links = [] }

let app =
  { label = "vectors:app"; crate = "vec_app"; crate_type = Bin "app"; edition = "2024";
    optimize = "0"; flags = []; root = "main.rs";
    sources = [ "lib.rs"; "main.rs"; "stat.rs"; "tool.sh" ]; links = [ stat; lib; native ] }

let check =
  { label = "vectors:check"; crate = "vec_check"; crate_type = Test; edition = "2021";
    optimize = "1"; flags = [ "-Cdebug-assertions=on" ]; root = "main.rs";
    sources = [ "data/deep/c.rs"; "lib.rs"; "main.rs"; "stat.rs" ]; links = [ lib ] }

let run_sources = [ "data/b.txt" ]
let is_executable source = source = "tool.sh"

(* The bytes that stand for what each dependency was built to. *)
let assumed target =
  match target.label with
  | "vectors:lib" -> "abcd"
  | "vectors:stat" -> "efgh"
  | "vectors:native" -> "ijkl"
  | label -> invalid_arg label

let test_executable = "vector test executable"

(* What the variant producer adds to lib.rs. *)
let producer_change = "// changed producer\n"

(* The hash is asked of the store's test tool, started with no shell. It reads its input to the
   end before it answers one line. *)
let hash tool bytes =
  let failed message = raise (Files.Failed (tool, message)) in
  (* A name without a slash is a file here, and not a program to look for in PATH. *)
  let program = if Filename.is_implicit tool then Filename.concat "." tool else tool in
  try
    let input, to_tool = Unix.pipe ~cloexec:true () in
    let from_tool, output = Unix.pipe ~cloexec:true () in
    let child = Unix.create_process program [| tool; "hash-blob" |] input output Unix.stderr in
    Unix.close input;
    Unix.close output;
    let to_tool = Unix.out_channel_of_descr to_tool in
    let from_tool = Unix.in_channel_of_descr from_tool in
    set_binary_mode_out to_tool true;
    (* A tool that ended early is told by its status. *)
    (try output_string to_tool bytes; close_out to_tool
     with Sys_error _ -> close_out_noerr to_tool);
    let answer = In_channel.input_all from_tool in
    close_in from_tool;
    let _, status = Unix.waitpid [] child in
    let is_digit = function '0' .. '9' | 'a' .. 'f' -> true | _ -> false in
    if status <> Unix.WEXITED 0 then failed "hash-blob failed";
    if String.length answer <> 68
       || not (String.starts_with ~prefix:"b3:" answer)
       || answer.[67] <> '\n'
       || not (String.for_all is_digit (String.sub answer 3 64))
    then failed "hash-blob printed no digest";
    String.init 32 (fun index ->
        Char.chr (int_of_string ("0x" ^ String.sub answer (3 + (2 * index)) 2)))
  with Unix.Unix_error (error, _, _) -> failed (Unix.error_message error)

let vectors tool fixtures =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let hash = hash tool in
  let blob bytes = { size = Int64.of_int (String.length bytes); digest = hash bytes } in
  let fixture name = Files.read (Filename.concat fixtures name) in
  let source name = fixture ("workspace/foundation/vectors/" ^ name) in
  let runner = blob (fixture "launcher.sh") in
  let identity =
    let payload = Buffer.create 512 in
    let str = put_str payload in
    Buffer.add_string payload "HBLD\005\003";
    List.iter str [ "rust"; "x86_64-linux"; platform; "launcher.sh" ];
    put_tag payload 2;
    put_list
      (fun payload (manifest, snapshot, basename, digest) ->
        List.iter (put_str payload) [ manifest; snapshot; basename ];
        Buffer.add_string payload digest)
      payload
      [ ("bootstrap/pins/vector/payload.sha256", "snapshot.sha256", "payload.tar.xz",
         String.init 32 Char.chr) ];
    put_list
      (fun payload (path, blob) ->
        put_str payload path;
        put_u32 payload 0o755;
        put_blob payload blob)
      payload
      [ ("driver.sh", blob (fixture "driver.sh")); ("launcher.sh", runner) ];
    put_list
      (fun payload (name, modules) -> put_str payload name; put_list put_str payload modules)
      payload
      [ ("base", [ "First"; "Second" ]); ("optional", [ "Extra" ]) ];
    hash ("homelab-build-toolchain-identity\000" ^ Buffer.contents payload)
  in
  (* The declared orders are the caller's; the format sorts. *)
  let close steps environment inputs consumed outputs =
    let by key = List.sort (fun a b -> String.compare (key a) (key b)) in
    let path (file : file) = file.path in
    { toolchain = "rust"; identity; runner; platform; scratch_root; steps;
      environment = by fst environment; inputs = by path inputs; consumed = by path consumed;
      outputs = by (fun (output : output) -> output.name) outputs }
  in
  let mounted name bytes =
    { path = "work/" ^ name; executable = is_executable name; blob = blob bytes }
  in
  let promised target =
    let crate = target.crate in
    let output name kind abi runs path =
      { name; kind; role = crate; abi; runs; source = File path }
    in
    match target.crate_type with
    | Rlib ->
        let name = "lib" ^ crate ^ ".rlib" in
        output name (Opaque ("rust", "rlib")) None false ("out/" ^ name)
    | Staticlib ->
        let name = "lib" ^ crate ^ ".a" in
        output name Static_archive (Some "c") false ("out/" ^ name)
    | Bin name -> output name Executable None true ("out/" ^ name)
    | Test -> output "test" Executable None true "test"
  in
  let directory target = "_outputs/" ^ target.crate in
  let mount target = Printf.sprintf "work/%s/%s" (directory target) (promised target).name in
  let compile ?(environment = environment) ?(change = "") ?(order = Fun.id) target =
    let literal text = [ Literal text ] in
    let rlibs = List.filter (fun link -> link.crate_type = Rlib) target.links in
    let archives = List.filter (fun link -> link.crate_type = Staticlib) target.links in
    let output = promised target in
    let argv =
      [ literal ("--edition=" ^ target.edition);
        literal ("--crate-name=" ^ target.crate);
        literal
          (match target.crate_type with
           | Rlib -> "--crate-type=rlib"
           | Staticlib -> "--crate-type=staticlib"
           | Bin _ -> "--crate-type=bin"
           | Test -> "--test");
        literal ("--target=" ^ platform);
        literal ("-Copt-level=" ^ target.optimize) ]
      @ List.map literal target.flags
      @ List.concat_map
          (fun link -> [ literal "--extern"; [ Literal (link.crate ^ "="); Mount (mount link) ] ])
          rlibs
      @ List.concat_map
          (fun link -> [ literal "-L"; literal ("dependency=" ^ directory link) ])
          rlibs
      @ List.map (fun link -> [ Literal "-Clink-arg="; Mount (mount link) ]) archives
      @ [ [ Mount ("work/" ^ target.root) ]; literal "-o"; [ Output output.name ] ]
    in
    let step =
      { program = Launcher; argv; cwd = "work"; stdin = Null; stdout = "stdout";
        stderr = "stderr" }
    in
    close [ step ] environment
      (List.map (fun name -> mounted name (source name ^ change)) (order target.sources))
      (List.map
         (fun link ->
           { path = mount link; executable = false; blob = blob (assumed link) })
         target.links)
      [ output ]
  in
  let run =
    let log name source =
      { name; kind = Log; role = name; abi = None; runs = false; source }
    in
    let step =
      { program = Mounted "test"; argv = [ [ Literal "--test-threads=1" ] ]; cwd = "work";
        stdin = Null; stdout = "out/stdout"; stderr = "out/stderr" }
    in
    close [ step ] environment
      (List.map (fun name -> mounted name (source name)) run_sources)
      [ { path = "test"; executable = true; blob = blob test_executable } ]
      [ log "stdout" (Stdout 0); log "stderr" (Stderr 0) ]
  in
  let row variant target id action =
    let bytes = encode action in
    String.concat "\t"
      [ variant; target.label; id; hex bytes; hex (hash ("homelab-build-action-key\000" ^ bytes)) ]
  in
  (* In the order of expected.tsv. The table is printed whole or not at all. *)
  let base = row "base" lib "compile" (compile lib) in
  let changed = row "producer" lib "compile" (compile ~change:producer_change lib) in
  let consumer = row "base" stat "compile" (compile stat) in
  let permuted =
    row "permuted" stat "compile"
      (compile ~environment:(List.rev environment) ~order:List.rev stat)
  in
  (* The changed producer is assumed to give the same bytes: nothing of the consumer moves. *)
  let unmoved = row "producer" stat "compile" (compile stat) in
  let rest =
    [ row "base" native "compile" (compile native);
      row "base" app "compile" (compile app);
      row "base" check "compile" (compile check);
      row "base" check "run" run ]
  in
  List.iter print_endline ([ base; changed; consumer; permuted; unmoved ] @ rest)
