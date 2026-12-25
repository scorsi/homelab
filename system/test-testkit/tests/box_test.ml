(* The cases follow "Checks" in docs/box.md. Only a child runs the box; fixtures,
   observations and cleanup use Unix independently of the verbs under test. *)

let ( / ) = Filename.concat
let executable = Unix.readlink "/proc/self/exe"
let read path = In_channel.with_open_bin path In_channel.input_all

let file ?(mode = 0o644) path bytes =
  Out_channel.with_open_bin path (fun out -> output_string out bytes);
  Unix.chmod path mode

let mkdir ?(mode = 0o755) path =
  Unix.mkdir path 0o700;
  Unix.chmod path mode

external entries : string -> string list = "hlab_testkit_entries"
external private_bind : string -> string -> unit = "hlab_passes_private_bind"

let stat path =
  match Unix.lstat path with
  | found -> Some found
  | exception Unix.Unix_error (ENOENT, _, _) -> None

let rec restore path =
  let info = Unix.lstat path in
  if info.st_kind = S_DIR then begin
    if info.st_perm land 0o700 <> 0o700 then Unix.chmod path (info.st_perm lor 0o700);
    List.iter (fun name -> restore (path / name)) (entries path)
  end

let rec erase path =
  if (Unix.lstat path).st_kind = S_DIR then begin
    List.iter (fun name -> erase (path / name)) (entries path);
    Unix.rmdir path
  end else Unix.unlink path

let rec snapshot path =
  let info = Unix.lstat path in
  let contents =
    match info.st_kind with
    | S_REG -> [read path], []
    | S_LNK -> [Unix.readlink path], []
    | S_DIR ->
        [], List.concat_map (fun name -> snapshot (path / name))
              (List.sort String.compare (entries path))
    | _ -> [], []
  in
  let bytes, children = contents in
  (path, info.st_kind, info.st_perm, bytes) :: children

let check what holds = if not holds then failwith what

let text what expected actual =
  if expected <> actual then failwith (Printf.sprintf "%s: expected %S, got %S" what expected actual)

let absent path = check (path ^ " still exists") (stat path = None)

let kind_mode kind mode path =
  let info = Unix.lstat path in
  check (path ^ ": wrong kind") (info.st_kind = kind);
  if info.st_perm <> mode then
    failwith (Printf.sprintf "%s: expected mode %04o, got %04o" path mode info.st_perm)

let contents ?(mode = 0o644) path bytes =
  kind_mode S_REG mode path;
  text path bytes (read path)

let fifo path =
  Unix.mkfifo path 0o600;
  Unix.chmod path 0o640

let status_text = function
  | Unix.WEXITED n -> Printf.sprintf "exit %d" n
  | Unix.WSIGNALED n -> Printf.sprintf "signal %d" n
  | Unix.WSTOPPED n -> Printf.sprintf "stopped by signal %d" n

let child ~cwd start =
  let capture = Filename.temp_dir ~temp_dir:cwd "streams-" ".test" in
  Fun.protect ~finally:(fun () -> erase capture) (fun () ->
    Out_channel.with_open_bin (capture / "out") (fun out ->
      Out_channel.with_open_bin (capture / "err") (fun err ->
        match Unix.fork () with
        | 0 ->
            Unix.dup2 (Unix.descr_of_out_channel out) Unix.stdout;
            Unix.dup2 (Unix.descr_of_out_channel err) Unix.stderr;
            close_out out;
            close_out err;
            (try
               let input, eof = Unix.pipe ~cloexec:true () in
               Unix.close eof;
               Unix.dup2 input Unix.stdin;
               Unix.close input;
               Unix.chdir cwd;
               Sys.set_signal Sys.sigterm Signal_default;
               Sys.set_signal Sys.sigalrm Signal_default;
               ignore (Unix.sigprocmask SIG_UNBLOCK [Sys.sigterm; Sys.sigalrm]);
               (* A broken command must not hang the suite, e.g. by opening a FIFO
                  for writing. The alarm survives exec and only bounds failures. *)
               ignore (Unix.alarm 30);
               start ()
             with exn ->
               Printf.eprintf "box_test: child: %s\n%!" (Printexc.to_string exn);
               Unix._exit 99)
        | pid ->
            let _, status = Unix.waitpid [] pid in
            status, read (capture / "out"), read (capture / "err"))))

let run ?(mask = 0o022) ?(ignore_term = false) ~cwd program arguments =
  let argv = Array.of_list (program :: arguments) in
  child ~cwd (fun () ->
    ignore (Unix.umask mask);
    if ignore_term then begin
      Sys.set_signal Sys.sigterm Signal_ignore;
      ignore (Unix.sigprocmask SIG_BLOCK [Sys.sigterm])
    end;
    Unix.execve program argv [|"LC_ALL=C"; "BOX_TEST_MARK=from-caller"|])

let expect args status stdout stderr (actual, out, err) =
  let command = String.concat " " args in
  if status <> actual || stdout <> out || stderr <> err then
    failwith (Printf.sprintf "%s: expected %s, stdout %S, stderr %S; got %s, stdout %S, stderr %S"
                command (status_text status) stdout stderr (status_text actual) out err)

let install dir name =
  let path = dir / name in
  Unix.symlink executable path;
  path

let box ?mask dir args = run ?mask ~cwd:dir (dir / "box") args

let ok ?mask ?(out = "") dir args = expect args (WEXITED 0) out "" (box ?mask dir args)

let refused dir args path reason =
  let before = snapshot dir in
  let diagnostic = Printf.sprintf "box: %s %s: %s\n" (List.hd args) path reason in
  let actual = box dir args in
  check ("a refusal changed the fixture: " ^ String.concat " " args) (before = snapshot dir);
  expect args (WEXITED 1) "" diagnostic actual

let each items visit =
  let errors = List.filter_map (fun item ->
    match visit item with
    | () -> None
    | exception Failure message -> Some message
    | exception exn -> Some (Printexc.to_string exn)) items in
  if errors <> [] then failwith (String.concat "\n  " errors)

let masks = [0o077; 0o022; 0o000]

let change_modes dir =
  each masks (fun mask ->
    let area = dir / Printf.sprintf "mask-%03o" mask in
    mkdir area;
    ignore (install area "box");
    let run = ok ~mask area in
    let data = area / "bytes" in
    run ["write"; "bytes"; "raw\\n\n\t"];
    contents data "raw\\n\n\t";
    run ["write"; data; "short"];
    contents data "short";
    run ["append"; "bytes"; "\n\\x"; "3"];
    contents data "short\n\\x\n\\x\n\\x";
    mkdir ~mode:0o750 (area / "existing");
    run ["mkdir"; "existing"; "existing/new/deep"; "second"];
    kind_mode S_DIR 0o750 (area / "existing");
    List.iter (fun name -> kind_mode S_DIR 0o755 (area / name))
      ["existing/new"; "existing/new/deep"; "second"];
    file ~mode:0o701 (area / "executable") "payload";
    run ["copy"; "executable"; "copy"];
    contents ~mode:0o755 (area / "copy") "payload";
    run ["rename"; "copy"; "renamed"];
    absent (area / "copy");
    contents ~mode:0o755 (area / "renamed") "payload";
    run ["link"; "not here"; "link"];
    text "target as given" "not here" (Unix.readlink (area / "link"));
    run ["fifo"; "pipe"];
    kind_mode S_FIFO 0o644 (area / "pipe");
    run ["mode"; "600"; "bytes"];
    contents ~mode:0o600 data "short\n\\x\n\\x\n\\x";
    run ["mode"; "0640"; "bytes"];
    contents ~mode:0o640 data "short\n\\x\n\\x\n\\x";
    run ["remove"; "renamed"; "link"; "pipe"; "second"];
    List.iter (fun name -> absent (area / name)) ["renamed"; "link"; "pipe"; "second"])

let missing = "No such file or directory"

let change_refusals dir =
  file (dir / "regular") "keep";
  mkdir (dir / "directory");
  Unix.symlink "regular" (dir / "link");
  fifo (dir / "pipe");
  let exists = "File exists" in
  let loop = "Too many levels of symbolic links" in
  each
    [ ["write"; "missing/file"; "x"], "missing/file", missing;
      ["write"; "directory"; "x"], "directory", "Is a directory";
      ["write"; "link"; "x"], "link", loop;
      ["write"; "pipe"; "x"], "pipe", "Invalid argument";
      ["append"; "missing"; "x"; "1"], "missing", missing;
      ["append"; "directory"; "x"; "1"], "directory", "Is a directory";
      ["append"; "link"; "x"; "1"], "link", loop;
      ["append"; "pipe"; "x"; "1"], "pipe", "Invalid argument";
      ["mkdir"; "regular"], "regular", "Not a directory";
      ["mkdir"; "regular/child"], "regular/child", "Not a directory";
      ["copy"; "regular"; "link"], "link", exists;
      ["copy"; "regular"; "missing/file"], "missing/file", missing;
      ["overlay"; "directory"; "missing"], "missing", missing;
      ["overlay"; "regular"; "directory"], "regular", "Not a directory";
      ["overlay"; "directory"; "regular"], "regular", "Not a directory";
      ["rename"; "missing"; "unused"], "missing", missing;
      ["rename"; "regular"; "missing/unused"], "regular", missing;
      ["rename"; "regular"; "link"], "link", exists;
      ["remove"; "missing"], "missing", missing;
      ["link"; "unused"; "link"], "link", exists;
      ["fifo"; "regular"], "regular", exists;
      ["mode"; "600"; "missing"], "missing", missing ]
    (fun (args, path, reason) -> refused dir args path reason)

let change_order dir =
  file (dir / "obstacle") "keep";
  let stop args path reason =
    expect args (WEXITED 1) "" (Printf.sprintf "box: %s %s: %s\n" (List.hd args) path reason)
      (box dir args)
  in
  stop ["mkdir"; "first"; "obstacle"; "last"] "obstacle" "Not a directory";
  kind_mode S_DIR 0o755 (dir / "first");
  contents (dir / "obstacle") "keep";
  absent (dir / "last");
  stop ["remove"; "first"; "missing"; "obstacle"] "missing" missing;
  absent (dir / "first");
  contents (dir / "obstacle") "keep"

let copy_tree dir =
  let source = dir / "source" in
  mkdir ~mode:0o750 source;
  mkdir ~mode:0o700 (source / "empty");
  file ~mode:0o740 (source / "x") "binary\000data";
  file ~mode:0o650 (source / "plain") "group execute only";
  Unix.symlink "missing target" (source / "link");
  each masks (fun mask ->
    let suffix = Printf.sprintf "%03o" mask in
    let copy = "copy-" ^ suffix and overlay = "overlay-" ^ suffix in
    mkdir ~mode:0o750 (dir / overlay);
    file (dir / overlay / "kept") "old";
    ok ~mask dir ["copy"; "source"; copy];
    ok ~mask dir ["overlay"; "source"; overlay];
    kind_mode S_DIR 0o755 (dir / copy);
    kind_mode S_DIR 0o750 (dir / overlay);
    contents (dir / overlay / "kept") "old";
    List.iter (fun name ->
      let destination = dir / name in
      contents ~mode:0o755 (destination / "x") "binary\000data";
      contents (destination / "plain") "group execute only";
      text "dangling link was copied as a link" "missing target"
        (Unix.readlink (destination / "link"));
      kind_mode S_DIR 0o755 (destination / "empty");
      check "empty directory was copied empty" (entries (destination / "empty") = []))
      [copy; overlay]);
  mkdir (dir / "incoming");
  mkdir (dir / "target");
  mkdir ~mode:0o750 (dir / "target" / "existing");
  mkdir (dir / "incoming" / "existing");
  file (dir / "incoming" / "existing" / "new") "merge";
  ok dir ["overlay"; "incoming"; "target"];
  kind_mode S_DIR 0o750 (dir / "target" / "existing");
  contents (dir / "target" / "existing" / "new") "merge";
  mkdir (dir / "collision");
  file (dir / "target" / "taken") "leave it";
  file (dir / "collision" / "taken") "do not replace";
  refused dir ["overlay"; "collision"; "target"] "target/taken" "File exists";
  Unix.unlink (dir / "collision" / "taken");
  Unix.symlink "nowhere" (dir / "collision" / "taken");
  refused dir ["overlay"; "collision"; "target"] "target/taken" "File exists";
  mkdir (dir / "special");
  fifo (dir / "special" / "pipe");
  let diagnostic verb = "box: " ^ verb ^ " special/pipe: neither a file, a directory nor a link\n" in
  each ["copy", "rejected"; "overlay", "target"] (fun (verb, destination) ->
    let args = [verb; "special"; destination] in
    expect args (WEXITED 1) "" (diagnostic verb) (box dir args);
    kind_mode S_FIFO 0o640 (dir / "special" / "pipe");
    absent (dir / destination / "pipe"))

let links_and_self_copy dir =
  mkdir (dir / "target");
  mkdir (dir / "other");
  Unix.symlink "target" (dir / "leading");
  ok dir ["mkdir"; "leading/new"];
  kind_mode S_DIR 0o755 (dir / "target" / "new");
  ok dir ["write"; "leading/new/file"; "bytes"];
  contents (dir / "target" / "new" / "file") "bytes";
  ok dir ["copy"; "leading"; "copied"];
  text "copy preserved the top-level link" "target" (Unix.readlink (dir / "copied"));
  each
    [ ["mkdir"; "leading"], "leading", "Not a directory";
      ["mkdir"; "leading/"], "leading/", "Not a directory";
      ["overlay"; "leading"; "other"], "leading", "Not a directory";
      ["overlay"; "other"; "leading"], "leading", "Not a directory";
      ["mode"; "600"; "leading"], "leading", "Too many levels of symbolic links";
      ["copy"; "target"; "target"], "target", "Invalid argument";
      ["copy"; "target"; "target/new/copy"], "target/new/copy", "Invalid argument";
      ["copy"; "target"; "leading/new/copy"], "leading/new/copy", "Invalid argument" ]
    (fun (args, path, reason) -> refused dir args path reason)

let remove_tree dir =
  mkdir (dir / "tree");
  let locked = dir / "tree" / "locked" in
  mkdir locked;
  file (locked / "inside") "delete me";
  mkdir (dir / "kept");
  file (dir / "kept" / "inside") "keep me";
  Unix.symlink "../kept" (dir / "tree" / "link");
  Unix.symlink "kept" (dir / "link");
  Unix.chmod locked 0o555;
  Fun.protect ~finally:(fun () ->
    (* Restore even if the verb fails after deleting just part of the tree. *)
    match stat locked with Some { st_kind = S_DIR; _ } -> Unix.chmod locked 0o755 | _ -> ())
    (fun () ->
      ok dir ["remove"; "tree"; "link"];
      absent (dir / "tree");
      absent (dir / "link");
      contents (dir / "kept" / "inside") "keep me")

let removal_boundaries dir =
  let root = dir / "root" and bound = dir / "bound" in
  mkdir root;
  mkdir bound;
  mkdir (root / "inside");
  mkdir (root / "tree");
  let mount = root / "tree" / "mount" in
  mkdir mount;
  file (root / "keep") "isolated root";
  file (bound / "keep") "mounted files";
  let in_box args prepare =
    child ~cwd:dir (fun () ->
      prepare ();
      exit (Box_main.main (Array.of_list ("box" :: args))))
  in
  let check_refusal path reason prepare =
    let args = ["remove"; path] in
    let before = snapshot dir in
    let actual = in_box args prepare in
    check ("remove changed fixture: " ^ path) (before = snapshot dir);
    expect args (WEXITED 1) "" (Printf.sprintf "box: remove %s: %s\n" path reason) actual
  in
  let dot_paths () =
    each [".", "/inside"; "..", "/inside"; "/", "/"; "inside/.", "/"; "inside/..", "/"]
      (fun (path, cwd) ->
        check_refusal path "Invalid argument" (fun () ->
          (* Even if the refusal disappears, / and .. only reach the fixture. The
             bind enters private user and mount namespaces and supplies CAP_SYS_CHROOT. *)
          private_bind bound mount;
          Unix.chroot root;
          Unix.chdir cwd;
          text "private root" "isolated root" (read "/keep")))
  in
  let mount_paths () =
    each ["tree"; "tree/mount"] (fun path ->
      let args = ["remove"; path] in
      let actual = in_box args (fun () ->
        private_bind bound mount;
        Unix.chdir root)
      in
      contents (bound / "keep") "mounted files";
      expect args (WEXITED 1) "" "box: remove tree/mount: Invalid cross-device link\n" actual)
  in
  each [dot_paths; mount_paths] (fun check -> check ())

let listing dir =
  mkdir (dir / "tree");
  file (dir / "tree" / "\195\169") "";
  file (dir / "tree" / "z") "four";
  Unix.symlink "." (dir / "tree" / "link");
  fifo (dir / "tree" / "fifo");
  file (dir / "tree" / "b.txt") "";
  mkdir (dir / "tree" / "b");
  file ~mode:0o744 (dir / "tree" / "b" / "x\nname") "run";
  ok ~out:("missing absent\ntree directory\ntree/b directory\n"
           ^ "tree/b/x\nname file executable 3\ntree/b.txt file plain 0\n"
           ^ "tree/fifo other\ntree/link link .\ntree/z file plain 4\n"
           ^ "tree/\195\169 file plain 0\ntree/link link .\n"
           ^ "tree/link/ link .\ntree/z/child absent\n")
    dir ["list"; "missing"; "tree"; "tree/link"; "tree/link/"; "tree/z/child"];
  Unix.symlink "tree" (dir / "cwd-link");
  expect ["root"] (WEXITED 0) (Unix.realpath (dir / "tree") ^ "\n") ""
    (run ~cwd:(dir / "cwd-link") (dir / "box") ["root"])

let same_tree dir =
  List.iter (fun (name, mode) ->
    let root = dir / name in
    mkdir root;
    mkdir (root / "sub");
    file (root / "sub" / "bytes") "one";
    file (root / "sub.txt") "same";
    file ~mode (root / "x") "mode";
    Unix.symlink "one" (root / "link"))
    ["A", 0o644; "B", 0o650];
  let compare out = ok ~out dir ["same-tree"; "A"; "B"] in
  Unix.chmod (dir / "B" / "sub") 0o700;
  compare "same\n";
  file (dir / "A" / "z") "A";
  file (dir / "B" / "a") "B";
  mkdir (dir / "B" / "branch");
  file (dir / "B" / "branch" / "child") "only the branch is listed";
  file (dir / "A" / "kind") "file";
  mkdir (dir / "B" / "kind");
  file (dir / "B" / "kind" / "child") "only the kind is listed";
  file (dir / "B" / "sub" / "bytes") "two";
  file (dir / "B" / "sub.txt") "diff";
  Unix.chmod (dir / "B" / "x") 0o750;
  Unix.unlink (dir / "B" / "link");
  Unix.symlink "two" (dir / "B" / "link");
  compare ("only in B: a\nonly in B: branch\ndiffer: kind\ndiffer: link\n"
           ^ "differ: sub.txt\ndiffer: sub/bytes\ndiffer: x\nonly in A: z\n");
  refused dir ["same-tree"; "A/z"; "B"] "A/z" "Not a directory";
  refused dir ["same-tree"; "A"; "B/a"] "B/a" "Not a directory"

let usage dir =
  file (dir / "keep") "keep me";
  let before = snapshot dir in
  each
    [ [], "VERB ARGUMENT...";
      ["unknown"; "extra"], "VERB ARGUMENT...";
      ["write"; "new"], "write PATH TEXT";
      ["write"; "keep"; "x"; "extra"], "write PATH TEXT";
      ["append"; "keep"; "x"], "append PATH TEXT COUNT";
      ["append"; "keep"; "x"; "1"; "extra"], "append PATH TEXT COUNT";
      ["append"; "keep"; "x"; "not a count"], "append PATH TEXT COUNT";
      ["append"; "keep"; "x"; "0"], "append PATH TEXT COUNT";
      ["append"; "keep"; "x"; "-1"], "append PATH TEXT COUNT";
      ["mkdir"], "mkdir PATH...";
      ["copy"; "keep"], "copy FROM TO";
      ["copy"; "keep"; "new"; "extra"], "copy FROM TO";
      ["overlay"; "keep"], "overlay FROM TO";
      ["overlay"; "keep"; "new"; "extra"], "overlay FROM TO";
      ["rename"; "keep"], "rename FROM TO";
      ["rename"; "keep"; "new"; "extra"], "rename FROM TO";
      ["remove"], "remove PATH...";
      ["link"; "keep"], "link TARGET PATH";
      ["link"; "keep"; "new"; "extra"], "link TARGET PATH";
      ["fifo"], "fifo PATH";
      ["fifo"; "new"; "extra"], "fifo PATH";
      ["mode"; "600"], "mode MODE PATH";
      ["mode"; "600"; "keep"; "extra"], "mode MODE PATH";
      ["mode"; "6x0"; "keep"], "mode MODE PATH";
      ["mode"; "008"; "keep"], "mode MODE PATH";
      ["mode"; "00"; "keep"], "mode MODE PATH";
      ["mode"; "00600"; "keep"], "mode MODE PATH";
      ["root"; "extra"], "root";
      ["list"], "list PATH...";
      ["same-tree"; "keep"], "same-tree A B";
      ["same-tree"; "keep"; "new"; "extra"], "same-tree A B" ]
    (fun (args, line) ->
      let actual = box dir args in
      check ("wrong command line changed the fixture: " ^ String.concat " " args)
        (before = snapshot dir);
      expect args (WEXITED 2) "" ("box: usage: box " ^ line ^ "\n") actual)

let write_plan dir name lines =
  file (dir / (name ^ ".plan")) (String.concat "" (List.map (fun line -> line ^ "\n") lines))

let start_plan ?ignore_term dir name status stdout stderr args =
  expect (name :: args) status stdout stderr (run ?ignore_term ~cwd:dir (dir / name) args)

let stand_in dir =
  ignore (install dir "first");
  ignore (install dir "second");
  let receiver = install dir "box-test-arguments" in
  let log = dir / "launches" in
  let plan = write_plan dir in
  let start = start_plan dir in
  plan "first"
    ["# ignored text"; "count " ^ log; "say first  line"; "when-argument yes";
     "say matched"; "exit 7"; "end"; "argument leading one"; "argument leading two";
     "exec " ^ receiver];
  let out = "from-caller\n\"leading one\"\n\"leading two\"\n\"yesterday\"\n\"tail\"\n" in
  start "first" (WEXITED 0) out "first  line\n" ["yesterday"; "tail"];
  contents log "first\n";
  start "first" (WEXITED 7) "" "first  line\nmatched\n" ["head"; "yes"; "tail"];
  contents log "first\nfirst\n";
  plan "second" ["say second"; "count " ^ log; "exit 0"];
  start "second" (WEXITED 0) "" "second\n" [];
  contents log "first\nfirst\nsecond\n";
  plan "first" ["say plan replaced"; "exit 255"];
  start "first" (WEXITED 255) "" "plan replaced\n" [];
  contents log "first\nfirst\nsecond\n";
  plan "first" ["when-argument go"; "argument leading"; "exec " ^ receiver;
                "count " ^ log; "end"; "exit 4"];
  start "first" (WEXITED 0) "from-caller\n\"leading\"\n\"go\"\n" "" ["go"];
  start "first" (WEXITED 4) "" "" [];
  contents log "first\nfirst\nsecond\n";
  each ["SIGTERM", Sys.sigterm; "SIGKILL", Sys.sigkill] (fun (name, signal) ->
    plan "first" ["say before signal"; "signal " ^ name; "say after signal"; "exit 0"];
    start_plan ~ignore_term:true dir "first" (WSIGNALED signal) "" "before signal\n" [])

let stand_in_failures dir =
  let first = install dir "first" and second = install dir "second" in
  let plan = write_plan dir in
  let start = start_plan dir in
  (* Nested blocks are forbidden, but the reason text is not specified. *)
  let nested () =
    plan "first" ["when-argument yes"; "when-argument no"; "end"; "end"; "exit 0"];
    let prefix = "first: first.plan:2: " in
    let status, out, err = run ~cwd:dir first [] in
    let complete_line =
      match String.split_on_char '\n' err with
      | [line; ""] -> String.starts_with ~prefix line && String.length line > String.length prefix
      | _ -> false
    in
    if status <> WEXITED 125 || out <> "" || not complete_line then
      failwith (Printf.sprintf "expected exit 125, empty stdout and %S with a reason; got %s, %S, %S"
                  prefix (status_text status) out err)
  in
  let no_plan () =
    start "second" (WEXITED 125) "" "second: no plan: No such file or directory\n" []
  in
  let cannot_exec () =
    plan "second" ["exec " ^ dir / "absent-program"];
    let status, out, err = run ~cwd:dir second [] in
    expect ["second"] (WEXITED 125) "" err (status, out, err);
    check ("exec failure: " ^ err)
      (match String.split_on_char '\n' err with
       | [line; ""] ->
           String.starts_with ~prefix:"second: " line
           && String.ends_with ~suffix:"No such file or directory" line
       | _ -> false)
  in
  each [no_plan; cannot_exec; nested] (fun check -> check ())

let validate_plan dir =
  ignore (install dir "first");
  let unused = dir / "no-count" in
  each
    [ 2, "unknown key: bogus", ["# allowed"; "bogus value"; "exit 0"], [];
      1, "unknown key: #", ["#"; "exit 0"], [];
      1, "not an absolute path", ["count relative"; "exit 0"], [];
      1, "not an absolute path", ["exec relative"], [];
      1, "not a status from 0 to 255", ["exit 256"], [];
      1, "not a status from 0 to 255", ["exit -1"], [];
      1, "not a status from 0 to 255", ["exit invalid"], [];
      1, "unknown signal: SIGINT", ["signal SIGINT"; "exit 0"], [];
      1, "end without when-argument", ["end"; "exit 0"], [];
      2, "when-argument without end", ["# allowed"; "when-argument yes"; "exit 0"], [];
      2, "a line after the last exec or exit", ["exit 0"; "say too late"], [];
      1, "the plan ends with neither exec nor exit", [], [];
      1, "the plan ends with neither exec nor exit", ["say no terminal"], [];
      3, "the plan ends with neither exec nor exit", ["when-argument yes"; "exit 0"; "end"], [];
      3, "unknown key: bogus", ["count " ^ unused; "say not yet"; "bogus value"; "exit 0"], [];
      3, "unknown key: bogus", ["when-argument yes"; "exit 0"; "bogus value"; "end"; "exit 0"],
        ["yes"];
      3, "unknown key: bogus", ["when-argument yes"; "exit 0"; "bogus value"; "end"; "exit 0"], [] ]
    (fun (line, reason, lines, args) ->
      write_plan dir "first" lines;
      let actual = run ~cwd:dir (dir / "first") args in
      absent unused;
      expect lines (WEXITED 125) "" (Printf.sprintf "first: first.plan:%d: %s\n" line reason) actual)

let suite () =
  let passed = ref 0 and failed = ref 0 in
  let test (name, body) =
    let dir = Filename.temp_dir ~temp_dir:(Sys.getcwd ()) "box-" ".test" in
    match
      Fun.protect ~finally:(fun () -> restore dir) (fun () ->
        ignore (install dir "box");
        body dir);
      erase dir
    with
    | () -> incr passed; Printf.printf "PASS %s\n%!" name
    | exception exn ->
        incr failed;
        Printf.eprintf "FAIL %s: %s; evidence: %s\n%!" name (Printexc.to_string exn) dir
  in
  List.iter test
    [ "each verb that changes files", change_modes;
      "each refusal of a verb that changes files",
        (fun dir -> each [change_refusals; change_order] (fun check -> check dir));
      "leading and final links, and a tree copied into itself", links_and_self_copy;
      "copy and overlay of a tree", copy_tree;
      "remove of a tree and of a link", remove_tree;
      "remove refuses dot, dot-dot, root and mount boundaries", removal_boundaries;
      "list: each kind, an absent path, the order of a tree", listing;
      "same-tree: equal trees and each line of difference", same_tree;
      "each wrong command line", usage;
      "the stand-in: each line of a plan", stand_in;
      "the stand-in: its own failures", stand_in_failures;
      "the stand-in: checks the whole plan before running a line", validate_plan ];
  Printf.printf "%d passed, %d failed\n%!" !passed !failed;
  if !failed <> 0 then exit 1

let () =
  match Filename.basename Sys.argv.(0) with
  | "box-test-arguments" ->
      print_endline (Sys.getenv "BOX_TEST_MARK");
      for i = 1 to Array.length Sys.argv - 1 do
        Printf.printf "%S\n" Sys.argv.(i)
      done
  | "box" | "first" | "second" -> exit (Box_main.main Sys.argv)
  | _ -> suite ()
