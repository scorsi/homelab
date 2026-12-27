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

(* Group 3. Use the harness's child subreaper so a broken box cannot leave a
   fixture behind. Observe any escaped child before cleaning it up. *)
external now : unit -> int = "hlab_host_clock_now"
external pidfd_open : int -> Unix.file_descr = "hlab_host_pidfd_open"
external pidfd_signal : Unix.file_descr -> int -> unit = "hlab_host_pidfd_send_signal"
external reaper_start :
  string * string array * string array * string *
  (Unix.file_descr * Unix.file_descr * Unix.file_descr) * int list ->
  int * Unix.file_descr * Unix.file_descr = "hlab_host_reaper_start"
external reaper_receive : Unix.file_descr -> int -> int * int * int = "hlab_host_reaper_receive"
external reaper_go : Unix.file_descr -> unit = "hlab_host_reaper_go"

(* A generous watchdog, independent of the short bounds the tests give to the
   box. The positive waits also get this margin; no fixture relies on a delay. *)
let patience_ms = 15_000
let patience = string_of_int patience_ms
let short_ms = 80
let short = string_of_int short_ms
let ms = 1_000_000

let kill_fd fd =
  match pidfd_signal fd Sys.sigkill with
  | () | exception Unix.Unix_error (ESRCH, _, _) -> ()

let children reaper =
  let proc = Printf.sprintf "/proc/%d/task/%d/children" reaper reaper in
  String.split_on_char ' ' (String.trim (read proc))
  |> List.filter_map int_of_string_opt

let clear_children reaper =
  let deadline = now () + patience_ms * ms in
  let rec clear seen =
    match children reaper with
    | [] -> seen
    | pids ->
        check "the reaper did not collect its children" (now () < deadline);
        List.iter (fun pid ->
          match pidfd_open pid with
          | fd ->
              Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
                if List.mem pid (children reaper) then kill_fd fd)
          | exception Unix.Unix_error (ESRCH, _, _) -> ()) pids;
        ignore (Unix.select [] [] [] 0.001);
        clear true
  in
  clear false

let receive_before control =
  let deadline = now () + patience_ms * ms in
  let rec receive () =
    let remaining = max 0 (Int.div (deadline - now () + ms - 1) ms) in
    let (kind, _, _) as message = reaper_receive control remaining in
    if kind = 0 && remaining > 0 then receive () else message
  in
  receive ()

let with_fd path flags mode run =
  let fd = Unix.openfile path flags mode in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> run fd)

let managed ?(mask = 0o022) ~cwd program args =
  let capture = Filename.temp_dir ~temp_dir:cwd "streams-" ".test" in
  let out = capture / "out" and err = capture / "err" in
  Fun.protect ~finally:(fun () -> erase capture) (fun () ->
    with_fd "/dev/null" [O_RDONLY; O_CLOEXEC] 0 (fun input ->
      with_fd out [O_WRONLY; O_CREAT; O_CLOEXEC] 0o600 (fun output ->
        with_fd err [O_WRONLY; O_CREAT; O_CLOEXEC] 0o600 (fun error ->
          let environment = [|"LC_ALL=C"; "BOX_TEST_MARK=from-caller"|] in
          let old = Unix.umask mask in
          let begin_at = now () in
          let reaper, control, failure =
            Fun.protect ~finally:(fun () -> ignore (Unix.umask old)) (fun () ->
              reaper_start (program, Array.of_list (program :: args), environment, cwd,
                            (input, output, error), []))
          in
          Fun.protect ~finally:(fun () -> Unix.close control; ignore (Unix.waitpid [] reaper))
            (fun () ->
              (* The reaper holds the command's PID until [go], even if exec failed. *)
              let kind, pid, _ = receive_before control in
              Unix.close failure;
              check ("the reaper could not start " ^ program) (kind = 2);
              let fd = pidfd_open pid in
              let collected = ref false in
              Fun.protect ~finally:(fun () ->
                Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
                  if not !collected then begin
                    kill_fd fd;
                    let stopped, _, _ = receive_before control in
                    check "the command did not end after SIGKILL" (stopped = 3 || stopped = 4);
                    ignore (clear_children reaper)
                  end))
                (fun () ->
                reaper_go control;
                let kind, value, ended_at = receive_before control in
                if kind = 0 then failwith ("watchdog waiting for: " ^ String.concat " " (program :: args));
                collected := kind = 3 || kind = 4;
                (* The command has ended, and its children are already
                   reparented to the subreaper before cleanup starts. *)
                let escaped = clear_children reaper in
                check ("a process outlived: " ^ String.concat " " (program :: args)) (not escaped);
                let status =
                  match kind with
                  | 3 -> Unix.WEXITED value
                  | 4 -> Unix.WSIGNALED value
                  | _ -> failwith (Printf.sprintf "unexpected reaper ending: %d %d" kind value)
                in
                (status, read out, read err), ended_at - begin_at))))))

let group_box ?mask dir args = managed ?mask ~cwd:dir (dir / "box") args

let rec command = function
  | [] -> []
  | [verb] -> verb
  | verb :: rest -> verb @ (";" :: command rest)

let group_expect ?mask ?(out = "") ?(err = "") dir status verbs =
  let args = command verbs in
  let result, elapsed = group_box ?mask dir args in
  expect args status out err result;
  elapsed

let group_ok ?mask ?out dir verbs =
  ignore (group_expect ?mask ?out dir (WEXITED 0) verbs)

let group_error dir err verbs =
  ignore (group_expect ~err dir (WEXITED 1) verbs)

let probe dir = install dir "box-test-probe"

let atomically path bytes =
  file (path ^ ".part") bytes;
  Unix.rename (path ^ ".part") path

let process_state pid =
  let description = read (Printf.sprintf "/proc/%d/stat" pid) in
  description.[String.rindex description ')' + 2]

let process_limit name pid =
  read (Printf.sprintf "/proc/%d/limits" pid)
  |> String.split_on_char '\n'
  |> List.find (String.starts_with ~prefix:name)

let address_limit = process_limit "Max address space"

let words text =
  String.split_on_char ' ' text |> List.filter (fun word -> word <> "")

let data_limit pid = String.concat " " (words (process_limit "Max data size" pid)) ^ "\n"

let block_bytes = lazy (String.make (2 * 1024 * 1024) 'z')

let describe paths =
  let one path =
    let info = Unix.lstat path in
    let found =
      match info.st_kind with
      | S_REG -> "file " ^ String.escaped (read path)
      | S_CHR -> Printf.sprintf "device %d" info.st_rdev
      | S_DIR -> "directory " ^ String.concat " " (List.sort String.compare (entries path))
      | _ -> "something else"
    in
    path ^ ": " ^ found ^ "\n"
  in
  String.concat "" (List.map one paths)

let fixture = function
  | ["exit"; code] -> exit (int_of_string code)
  | ["signal"] -> Unix.kill (Unix.getpid ()) Sys.sigterm
  | ["report"] ->
      check "the program inherited /dev/null as stdin"
        ((Unix.fstat Unix.stdin).st_rdev = (Unix.stat "/dev/null").st_rdev
         && (Unix.fstat Unix.stdin).st_kind = S_CHR);
      Out_channel.with_open_bin "made-by-program" ignore;
      Printf.printf "%s\n%!" (Sys.getenv "BOX_TEST_MARK");
      prerr_endline "program stderr";
      exit 3
  | ["hold"; ready] ->
      atomically ready (Printf.sprintf "%d\n" (Unix.getpid ()));
      ignore (Unix.select [] [] [] (-1.));
      failwith "fixture unexpectedly returned"
  | ["mark"; path] -> atomically path "producer\n"
  | ["block"; returned] ->
      check "first write was short" (Unix.single_write_substring Unix.stdout "!" 0 1 = 1);
      atomically returned "first write returned\n";
      output_string stdout (Lazy.force block_bytes);
      flush stdout
  | ["zombie"; pidfile] ->
      let pid = int_of_string (String.trim (read pidfile)) in
      let deadline = now () + patience_ms * ms in
      while process_state pid <> 'Z' do
        check "the fixture did not become a zombie" (now () < deadline);
        ignore (Unix.select [] [] [] 0.001)
      done
  | ["map"; limit] ->
      let limit = string_of_int (int_of_string limit) in
      check "the soft and hard limits differ from the requested value"
        (words (address_limit (Unix.getpid ()))
         = ["Max"; "address"; "space"; limit; limit; "bytes"]);
      print_endline (address_limit (Unix.getppid ()));
      with_fd "mapping" [O_RDONLY; O_CLOEXEC] 0 (fun fd ->
        match Unix.map_file fd Bigarray.char Bigarray.c_layout false [|2 * int_of_string limit|] with
        | _ -> failwith "the program mapped beyond its address-space limit"
        | exception Unix.Unix_error (ENOMEM, _, _) -> print_endline "mapping refused")
  | ["data-limit"] -> print_string (data_limit (Unix.getpid ()))
  | ["allocate-data"; size] ->
      print_string (data_limit (Unix.getpid ()));
      print_string (data_limit (Unix.getppid ()));
      (match Bytes.create (int_of_string size) with
       | bytes -> failwith (Printf.sprintf "allocated %d bytes beyond the data limit" (Bytes.length bytes))
       | exception Out_of_memory -> print_endline "allocation refused")
  (* Group 5: a program under a binding says what it finds, in a file. *)
  | "look" :: out :: paths -> file out (describe paths)
  | "look-hold" :: ready :: out :: paths ->
      file out (describe paths);
      atomically ready "ready\n";
      ignore (Unix.select [] [] [] (-1.));
      failwith "fixture unexpectedly returned"
  | ["who"; out] -> file out (Printf.sprintf "%d %d\n" (Unix.getuid ()) (Unix.getgid ()))
  (* Group 6: wait until the process whose number the file holds has ended and was collected. *)
  | ["gone"; pidfile] ->
      let pid = int_of_string (String.trim (read pidfile)) in
      let deadline = now () + patience_ms * ms in
      while Sys.file_exists (Printf.sprintf "/proc/%d" pid) do
        check "the process did not end" (now () < deadline);
        ignore (Unix.select [] [] [] 0.001)
      done
  | ["create"; path] ->
      with_fd path [O_WRONLY; O_CREAT; O_EXCL] 0o666 (fun _ -> ())
  | ["sigpipe-inherited"] ->
      let action = Sys.signal Sys.sigpipe Signal_default in
      let blocked = Unix.sigprocmask SIG_BLOCK [] in
      check "SIGPIPE is not ignored" (action = Signal_ignore);
      check "SIGPIPE is not blocked" (List.mem Sys.sigpipe blocked)
  | ["write-failing-output"; sink] ->
      let output = Unix.fstat Unix.stdout in
      (match sink with
       | "full" ->
           check "stdout is not /dev/full"
             (output.st_kind = S_CHR && output.st_rdev = (Unix.stat "/dev/full").st_rdev)
       | "closed" | "ignore" ->
           check "stdout is not a pipe" (output.st_kind = S_FIFO);
           if sink = "ignore" then Sys.set_signal Sys.sigpipe Signal_ignore
       | _ -> failwith "unknown failing output fixture");
      for _ = 1 to 2 do
        match Unix.single_write_substring Unix.stdout "!" 0 1 with
        | count -> failwith (Printf.sprintf "write unexpectedly returned %d" count)
        | exception Unix.Unix_error (error, _, _) -> prerr_endline (Unix.error_message error)
      done
  | _ -> failwith "unknown box-test-probe arguments"

let several_verbs dir =
  group_ok ~out:"joined file plain 13\n" dir
    [["write"; "joined"; "first"]; ["append"; "joined"; "-second\n"; "1"];
     ["list"; "joined"]];
  contents (dir / "joined") "first-second\n";
  group_error dir "box: append absent: No such file or directory\n"
    [["write"; "kept"; "before"]; ["append"; "absent"; "x"; "1"];
     ["write"; "later"; "after"]];
  contents (dir / "kept") "before";
  absent (dir / "later");
  let before = snapshot dir in
  let write = ["write"; "unexpected"; "text"] in
  each
    [write @ [";"; "unknown"], "VERB ARGUMENT...";
     ";" :: write, "VERB ARGUMENT...";
     write @ [";"], "VERB ARGUMENT...";
     write @ [";"; ";"] @ write, "VERB ARGUMENT...";
     ["write"; "unexpected"; ";"], "write PATH TEXT";
     write @ [";"; "signal"; "unused"; "SIGINT"], "signal NAME SIGNAL";
     write @ [";"; "wait"; "unused"; "0"], "wait NAME MS"]
    (fun (args, usage) ->
      let actual, _ = group_box dir args in
      check "a malformed command changed files" (snapshot dir = before);
      expect args (WEXITED 2) "" ("box: usage: box " ^ usage ^ "\n") actual)

let start_and_wait dir =
  let program = probe dir in
  let run = group_ok ~mask:0o077 dir in
  run [["start"; "reported"; "--"; program; "report"]; ["wait"; "reported"; patience]];
  contents ~mode:0o600 (dir / "made-by-program") "";
  let pid = read (dir / "reported.pid") in
  check "the PID file is not a positive number with a line feed"
    (match int_of_string_opt (String.trim pid) with
     | Some number -> number > 0 && pid = Printf.sprintf "%d\n" number
     | None -> false);
  contents (dir / "reported.pid") pid;
  contents (dir / "reported.out") "from-caller\n";
  contents (dir / "reported.err") "program stderr\n";
  contents (dir / "reported.status") "exited 3\n";
  let hold name = ["start"; name; "--"; program; "hold"; dir / (name ^ ".ready")] in
  let ready name = ["await-file"; name ^ ".ready"; patience] in
  run [hold "signal"; ready "signal"; ["signal"; "signal"; "SIGTERM"]; ["wait"; "signal"; patience]];
  contents (dir / "signal.status") "signaled SIGTERM\n";
  run [hold "unfinished"; ready "unfinished"];
  absent (dir / "unfinished.status");
  (* The final cleanup would also kill this child. Observe that wait collects
     it before writing the status, rather than letting cleanup do the work. *)
  let tracer = install dir "box-test-trace" in
  let trace = dir / "deadline.trace" in
  let args = command
      [hold "timed"; ready "timed"; ["wait"; "timed"; short]; ["write"; "after-timeout"; "x"]] in
  let result, _ = managed ~cwd:dir tracer (trace :: (dir / "box") :: args) in
  expect args (WEXITED 1) "" ("box: wait timed: not ended after " ^ short ^ " ms\n") result;
  contents (dir / "timed.status") "signaled SIGKILL\n";
  absent (dir / "after-timeout");
  let pid = Int64.of_string (String.trim (read (dir / "timed.pid"))) in
  let calls = Reader.calls (Reader.read trace) "0" in
  let collected (call : Reader.call) = call.name = "wait4" && call.returned = Some (Value pid) in
  let status_written (call : Reader.call) =
    List.exists (function
      | Reader.Descriptor (_, Some path) -> path = dir / "timed.status"
      | _ -> false) call.arguments
  in
  let collection = List.find_opt collected calls and written = List.find_opt status_written calls in
  check "wait did not collect the child before writing timed.status"
    (match collection, written with Some a, Some b -> a.index < b.index | _ -> false);
  group_error dir ("box: wait run-timed: not ended after " ^ short ^ " ms\n")
    [["run"; "run-timed"; short; "--"; program; "hold"; dir / "run-timed.ready"]];
  contents (dir / "run-timed.status") "signaled SIGKILL\n"

let start_refusals dir =
  let program = probe dir in
  each [ "pid"; "out"; "err"; "status" ] (fun suffix ->
    let name = "taken-" ^ suffix in
    let path = name ^ "." ^ suffix in
    file (dir / path) "existing";
    let args = ["start"; name; "--"; program; "mark"; dir / "unexpected"] in
    let before = snapshot dir in
    group_error dir ("box: start " ^ path ^ ": File exists\n") [args];
    check ("colliding output created files: " ^ suffix) (before = snapshot dir));
  each [["start"; "plain"]; ["start-blocked"; "blocked"]; ["run"; "run"; patience]]
    (fun verb ->
      let name = List.nth verb 1 in
      let missing = dir / "no-executable" in
      group_error dir ("box: start " ^ missing ^ ": No such file or directory\n")
        [verb @ ["--"; missing]];
      contents (dir / (name ^ ".out")) "";
      contents (dir / (name ^ ".err")) "";
      absent (dir / (name ^ ".pid"));
      absent (dir / (name ^ ".status")));
  each [["wait"; "unknown"; short]; ["signal"; "unknown"; "SIGKILL"];
        ["await-blocked"; "unknown"; short]] (fun args ->
    group_error dir ("box: " ^ List.hd args ^ " unknown: No such process\n") [args]);
  each [["wait"; "finished-wait"; short]; ["signal"; "finished-signal"; "SIGKILL"];
        ["await-blocked"; "finished-await-blocked"; short]] (fun args ->
    let name = List.nth args 1 in
    group_error dir ("box: " ^ List.hd args ^ " " ^ name ^ ": No such process\n")
      [["run"; name; patience; "--"; program; "exit"; "0"]; args]);
  group_error dir "box: drain normal: Invalid argument\n"
    [["start"; "normal"; "--"; program; "exit"; "0"]; ["drain"; "normal"]];
  group_error dir "box: await-blocked ended: No such process\n"
    [["start-blocked"; "ended"; "--"; program; "exit"; "0"];
     ["run"; "observer"; patience; "--"; program; "zombie"; dir / "ended.pid"];
     ["await-blocked"; "ended"; short]]

let blocked_output dir =
  let program = probe dir in
  group_ok ~out:"blocked.out file plain 0\nreturned absent\n" dir
    [["start-blocked"; "blocked"; "--"; program; "block"; dir / "returned"];
     ["await-blocked"; "blocked"; patience]; ["list"; "blocked.out"; "returned"];
     ["drain"; "blocked"]; ["wait"; "blocked"; patience]];
  contents (dir / "blocked.status") "exited 0\n";
  check "drain did not preserve the exact output bytes"
    (read (dir / "blocked.out") = "!" ^ Lazy.force block_bytes);
  contents (dir / "returned") "first write returned\n";
  group_error dir "box: drain drained: Invalid argument\n"
    [["start-blocked"; "drained"; "--"; program; "exit"; "0"]; ["drain"; "drained"];
     ["drain"; "drained"]];
  group_error dir ("box: await-blocked sleeping: not blocked after " ^ short ^ " ms\n")
    [["start-blocked"; "sleeping"; "--"; program; "hold"; dir / "sleeping.ready"];
     ["await-file"; "sleeping.ready"; patience]; ["await-blocked"; "sleeping"; short]]

let await_file dir =
  let program = probe dir in
  group_ok ~out:"event file plain 9\n" dir
    [["start"; "writer"; "--"; program; "mark"; dir / "event"];
     ["await-file"; "event"; patience]; ["list"; "event"]; ["wait"; "writer"; patience]];
  contents (dir / "event") "producer\n";
  let elapsed =
    group_expect dir (WEXITED 1) ~err:("box: await-file missing: not there after " ^ short ^ " ms\n")
      [["await-file"; "missing"; short]]
  in
  check "await-file returned before its deadline" (elapsed >= short_ms * ms)

let limit_address_space dir =
  let program = probe dir in
  (* Leave room for OCaml's virtual reservation for the minor heaps. The
     attempted mapping is larger than the limit without touching its pages. *)
  let limit = "536870912" in
  file (dir / "mapping") "";
  Unix.truncate (dir / "mapping") (2 * int_of_string limit);
  let parent_limit = address_limit (Unix.getpid ()) in
  group_ok dir
    [["limit-address-space"; limit]; ["run"; "limited"; patience; "--"; program; "map"; limit]];
  contents (dir / "limited.status") "exited 0\n";
  contents (dir / "limited.out") (parent_limit ^ "\nmapping refused\n");
  let nested = install dir "first" in
  write_plan dir "first"
    (List.map (fun argument -> "argument " ^ argument)
       ["limit-address-space"; "1073741824"; ";"; "start"; "too-high"; "--"; program; "exit"; "0"]
     @ ["exec " ^ dir / "box"]);
  group_ok dir [["limit-address-space"; limit]; ["run"; "nested"; patience; "--"; nested]];
  contents (dir / "nested.status") "exited 1\n";
  contents (dir / "nested.err") ("box: start " ^ program ^ ": Operation not permitted\n")

let resize_replace_alive dir =
  let program = probe dir in
  file (dir / "data") "original";
  let size = 1024 * 1024 in
  group_ok dir [["resize"; "data"; string_of_int size]];
  check "resize did not preserve the prefix and zero-fill the extension"
    (read (dir / "data") = "original" ^ String.make (size - 8) '\000');
  group_ok dir [["resize"; "data"; "3"]];
  contents (dir / "data") "ori";
  file (dir / "replacement") "new";
  group_ok dir [["replace"; "replacement"; "data"]];
  contents (dir / "data") "new";
  absent (dir / "replacement");
  mkdir (dir / "directory");
  refused dir ["replace"; "data"; "missing"] "missing" "No such file or directory";
  refused dir ["replace"; "data"; "directory"] "directory" "Invalid argument";
  refused dir ["replace"; "missing"; "data"] "missing" "No such file or directory";
  refused dir ["resize"; "directory"; "1"] "directory" "Is a directory";
  refused dir ["resize"; "missing"; "1"] "missing" "No such file or directory";
  Unix.symlink "data" (dir / "data-link");
  refused dir ["resize"; "data-link"; "1"] "data-link" "Too many levels of symbolic links";
  fifo (dir / "pipe");
  refused dir ["resize"; "pipe"; "1"] "pipe" "Invalid argument";
  file (dir / "invalid.pid") "not a pid\n";
  refused dir ["alive"; "invalid.pid"] "invalid.pid" "Invalid argument";
  group_ok ~out:"alive\ngone\ngone\n" dir
    [["start"; "life"; "--"; program; "hold"; dir / "life.ready"];
     ["await-file"; "life.ready"; patience]; ["alive"; "life.pid"];
     ["signal"; "life"; "SIGKILL"];
     ["run"; "observer"; patience; "--"; program; "zombie"; dir / "life.pid"];
     ["alive"; "life.pid"]; ["wait"; "life"; patience]; ["alive"; "life.pid"]];
  contents (dir / "observer.status") "exited 0\n";
  contents (dir / "life.status") "signaled SIGKILL\n"

let group_plan dir =
  let first = install dir "first" and second = install dir "second" in
  let ready = dir / "waiting" and event = dir / "event with spaces" in
  let plan = write_plan dir in
  let start name status out err args =
    let result, _ = managed ~cwd:dir (dir / name) args in
    expect (name :: args) status out err result
  in
  file (dir / "number") "replaced\n";
  plan "first"
    ["pid " ^ dir / "number"; "here cwd"; "mark " ^ ready; "wait " ^ event ^ " " ^ patience;
     "append " ^ dir / "lines" ^ " one  two"; "exit 0"];
  plan "second"
    ["wait " ^ ready ^ " " ^ patience; "mark " ^ event; "exit 0"];
  group_ok dir
    [["start"; "first"; "--"; first]; ["start"; "second"; "--"; second];
     ["wait"; "first"; patience]; ["wait"; "second"; patience]];
  contents (dir / "first.status") "exited 0\n";
  contents (dir / "second.status") "exited 0\n";
  contents (dir / "number") (read (dir / "first.pid"));
  contents (dir / "cwd") (Unix.realpath dir ^ "\n");
  contents event "";
  contents (dir / "lines") "one  two\n";
  let once = dir / "once" and link = dir / "link with spaces" in
  plan "first"
    ["mark " ^ dir / "lines"; "once " ^ once; "append " ^ dir / "once-log" ^ " once"; "end";
     "when-file " ^ once; "append " ^ dir / "lines" ^ " every start"; "end";
     "when-file " ^ dir / "missing"; "say must not run"; "end";
     "when-file " ^ dir / "missing"; "exit 9"; "end"; "exit 0"];
  start "first" (WEXITED 0) "" "" [];
  start "first" (WEXITED 0) "" "" [];
  contents once "";
  contents (dir / "once-log") "once\n";
  contents (dir / "lines") "one  two\nevery start\nevery start\n";
  plan "second" ["link ../target " ^ link; "exit 0"];
  start "second" (WEXITED 0) "" "" [];
  text "plan link target" "../target" (Unix.readlink link);
  start "second" (WEXITED 125) "" ("second: link " ^ link ^ ": File exists\n") [];
  let receiver = install dir "box-test-arguments" and program = probe dir in
  plan "first" ["argument added"; "run " ^ receiver; "exec " ^ receiver];
  let seen = "from-caller\n\"added\"\n\"original\"\n" in
  start "first" (WEXITED 0) (seen ^ seen) "" ["original"];
  plan "first" ["argument exit"; "argument 4"; "run " ^ program; "say too late"; "exit 0"];
  start "first" (WEXITED 4) "" "" [];
  plan "first" ["argument signal"; "run " ^ program; "say too late"; "exit 0"];
  start "first" (WEXITED 143) "" "" [];
  let no_program = dir / "no-executable" in
  plan "first" ["run " ^ no_program; "exit 0"];
  start "first" (WEXITED 125) "" ("first: run " ^ no_program ^ ": No such file or directory\n") [];
  let missing = dir / "missing with spaces" in
  plan "first" ["wait " ^ missing ^ " " ^ short; "say too late"; "exit 0"];
  start "first" (WEXITED 125) "" ("first: wait " ^ missing ^ ": not there after " ^ short ^ " ms\n") []

let group_plan_refusals dir =
  ignore (install dir "first");
  let path = dir / "not-created" in
  each
    [ "not a number of milliseconds from 1", ["wait " ^ path ^ " 0"; "exit 0"];
      "not a name", ["here some/file"; "exit 0"];
      "not a path, a space and a number of milliseconds", ["wait " ^ path; "exit 0"];
      "not a path, a space and a text", ["append " ^ path; "exit 0"];
      "not a target, a space and a path", ["link target"; "exit 0"];
      "once without end", ["once " ^ path; "exit 0"];
      "when-file without end", ["when-file " ^ path; "exit 0"];
      "a once inside another", ["when-file " ^ path; "once " ^ path; "end"; "end"; "exit 0"];
      "not a key, a space and a value: mark", ["mark"; "exit 0"] ]
    (fun (reason, lines) ->
      let nested = String.starts_with ~prefix:"a once" reason in
      write_plan dir "first" (("mark " ^ path) :: lines);
      start_plan dir "first" (WEXITED 125) ""
        (Printf.sprintf "first: first.plan:%d: %s\n" (if nested then 3 else 2) reason) [];
      absent path)

(* Group 4: formulate the bytes independently of the hexadecimal input. *)
let write_bytes dir =
  let bytes = String.init 256 Char.chr in
  let hex =
    List.init 256 (fun n -> if n land 1 = 0 then Printf.sprintf "%02x" n else Printf.sprintf "%02X" n)
    |> String.concat ""
  in
  ok ~mask:0o077 dir ["write-bytes"; "all-bytes"; hex];
  contents (dir / "all-bytes") bytes;
  ok dir ["write-bytes"; "empty"; ""];
  contents (dir / "empty") "";
  ok dir ["write-bytes"; "all-bytes"; ""];
  contents (dir / "all-bytes") "";
  refused dir ["write-bytes"; "missing/bytes"; "00"] "missing/bytes" "No such file or directory"

let append_bytes dir =
  file (dir / "data") "prefix";
  ok dir ["append-bytes"; "data"; "00aB7fFF"; "1000000"];
  let path = dir / "data" in
  let size = 4_000_006 in
  check "one million four-byte appends gave the wrong size" ((Unix.stat path).st_size = size);
  In_channel.with_open_bin path (fun input ->
    text "prefix and first append" "prefix\000\171\127\255" (really_input_string input 10);
    seek_in input (size - 4);
    text "last append" "\000\171\127\255" (really_input_string input 4));
  let before = snapshot dir in
  ok dir ["append-bytes"; "data"; ""; "1000000"];
  check "appending empty bytes changed the file" (snapshot dir = before);
  refused dir ["append-bytes"; "missing"; "ff"; "1"] "missing" "No such file or directory"

let patch_bytes dir =
  file (dir / "data") "abcdef";
  ok dir ["patch"; "data"; "0002"; "00fF"];
  contents (dir / "data") "ab\000\255ef";
  ok dir ["patch"; "data"; "5"; "7E"];
  contents (dir / "data") "ab\000\255e~";
  ok dir ["patch"; "data"; "0"; ""];
  ok dir ["patch"; "data"; "6"; ""];
  contents (dir / "data") "ab\000\255e~";
  mkdir (dir / "directory");
  Unix.symlink "data" (dir / "link");
  fifo (dir / "pipe");
  each
    ["data", "5", "0102", "Invalid argument";
     "data", "6", "01", "Invalid argument";
     "data", "7", "", "Invalid argument";
     "data", "7", "01", "Invalid argument";
     "data", "9223372036854775807", "01", "Invalid argument";
     "directory", "0", "01", "Is a directory";
     "link", "0", "01", "Too many levels of symbolic links";
     "pipe", "0", "01", "Invalid argument";
     "missing", "0", "01", "No such file or directory"]
    (fun (path, offset, hex, reason) ->
      refused dir ["patch"; path; offset; hex] path reason)

let bytes_usage dir =
  file (dir / "kept") "before";
  let before = snapshot dir in
  let invalid args syntax =
    let args = ["write"; "kept"; "must not run"; ";"] @ args in
    let actual = box dir args in
    check "a malformed byte command changed files" (snapshot dir = before);
    expect args (WEXITED 2) "" ("box: usage: box " ^ syntax ^ "\n") actual
  in
  each ["0"; "012"; "g0"; "0G"; " 0"; "+0"] (fun hex ->
    invalid ["write-bytes"; "new"; hex] "write-bytes PATH HEX";
    invalid ["append-bytes"; "kept"; hex; "1"] "append-bytes PATH HEX COUNT";
    invalid ["patch"; "kept"; "0"; hex] "patch PATH OFFSET HEX");
  each [""; "-1"; "+1"; "0x1"; "1_0"; " 1"; "18446744073709551616"] (fun offset ->
    invalid ["patch"; "kept"; offset; "00"] "patch PATH OFFSET HEX");
  invalid ["append-bytes"; "kept"; "01"; "0"] "append-bytes PATH HEX COUNT"

let limit_data dir =
  let program = probe dir in
  let before = data_limit (Unix.getpid ()) in
  let limit = "67108864" in
  let limited = "Max data size 67108864 67108864 bytes\n" in
  let allocation = [program; "allocate-data"; "100663296"] in
  group_ok dir
    [["run"; "before"; patience; "--"; program; "data-limit"];
     ["limit-data"; limit];
     ["start"; "started"; "--"] @ allocation;
     ["wait"; "started"; patience];
     ["start-blocked"; "blocked"; "--"] @ allocation;
     ["drain"; "blocked"];
     ["wait"; "blocked"; patience];
     ["run"; "ran"; patience; "--"] @ allocation];
  contents (dir / "before.status") "exited 0\n";
  contents (dir / "before.out") before;
  List.iter (fun name ->
    contents (dir / (name ^ ".status")) "exited 0\n";
    contents (dir / (name ^ ".out")) (limited ^ before ^ "allocation refused\n"))
    ["started"; "blocked"; "ran"];
  let stand_in = install dir "first" in
  write_plan dir "first" ["argument data-limit"; "run " ^ program; "exit 0"];
  let result, _ = managed ~cwd:dir stand_in [] in
  expect ["first"] (WEXITED 0) before "" result

(* Group 5: "For the store's cases" in docs/box.md, one case for each row of its table. *)
let under name program = ["run"; name; patience; "--"; program]

let exited dir name =
  contents (dir / (name ^ ".status")) "exited 0\n";
  contents (dir / (name ^ ".err")) ""

let bound_reads dir =
  let program = probe dir in
  file (dir / "from") "from bytes";
  file (dir / "onto") "onto bytes";
  mkdir (dir / "from-dir");
  file (dir / "from-dir" / "inside-from") "";
  mkdir (dir / "onto-dir");
  file (dir / "onto-dir" / "inside-onto") "";
  group_ok dir
    [under "before" program @ ["look"; "before.seen"; "onto"];
     ["bound"; "from"; "onto"]; ["bound"; "from-dir"; "onto-dir"];
     under "first" program @ ["look"; "first.seen"; "onto"; "onto-dir"];
     under "second" program @ ["look"; "second.seen"; "onto"; "onto-dir"];
     ["copy"; "onto"; "box.seen"]; ["copy"; "onto-dir"; "box.seen-dir"]];
  List.iter (exited dir) ["before"; "first"; "second"];
  contents (dir / "before.seen") "onto: file onto bytes\n";
  List.iter (fun name ->
    contents (dir / name) "onto: file from bytes\nonto-dir: directory inside-from\n")
    ["first.seen"; "second.seen"];
  contents (dir / "box.seen") "onto bytes";
  check "the box saw the bound directory" (entries (dir / "box.seen-dir") = ["inside-onto"]);
  (* While a program is bound, neither the box nor anything outside sees it. *)
  group_ok dir
    [["bound"; "from"; "onto"];
     ["start"; "holder"; "--"; program; "look-hold"; "holder.ready"; "holder.seen"; "onto"];
     ["await-file"; "holder.ready"; patience]; ["copy"; "onto"; "box.during"];
     ["signal"; "holder"; "SIGKILL"]; ["wait"; "holder"; patience]];
  contents (dir / "holder.seen") "onto: file from bytes\n";
  contents (dir / "box.during") "onto bytes";
  contents (dir / "onto") "onto bytes";
  (* The user and group are the box's; what the program starts sees the binding too. *)
  let stand_in = install dir "first" in
  write_plan dir "first"
    ["argument look"; "argument child.seen"; "argument onto"; "run " ^ program; "exit 0"];
  group_ok dir
    [["bound"; "from"; "onto"]; under "who" program @ ["who"; "who.seen"];
     under "child" stand_in];
  List.iter (exited dir) ["who"; "child"];
  contents (dir / "who.seen") (Printf.sprintf "%d %d\n" (Unix.getuid ()) (Unix.getgid ()));
  contents (dir / "child.seen") "onto: file from bytes\n"

let bound_two dir =
  let program = probe dir in
  List.iter (fun name -> file (dir / name) name) ["a"; "b"; "x"; "y"];
  group_ok dir
    [["bound"; "a"; "x"]; ["bound"; "b"; "y"];
     under "both" program @ ["look"; "both.seen"; "x"; "y"]];
  exited dir "both";
  contents (dir / "both.seen") "x: file a\ny: file b\n";
  (* They are made in their order: the later one on a path covers the earlier. *)
  group_ok dir
    [["bound"; "a"; "x"]; ["bound"; "b"; "x"]; under "order" program @ ["look"; "order.seen"; "x"]];
  exited dir "order";
  contents (dir / "order.seen") "x: file b\n"

let bound_device dir =
  let program = probe dir in
  file (dir / "onto") "a regular file";
  group_ok dir
    [["bound"; "/dev/null"; "onto"]; under "device" program @ ["look"; "device.seen"; "onto"];
     ["copy"; "onto"; "box.seen"]];
  exited dir "device";
  contents (dir / "device.seen")
    (Printf.sprintf "onto: device %d\n" (Unix.stat "/dev/null").st_rdev);
  contents (dir / "box.seen") "a regular file";
  contents (dir / "onto") "a regular file"

(* A start that fails for its bindings: the text, two empty files, no number and no status,
   and nothing run. *)
let failed_start dir ~verb ~name ~reason bindings =
  let program = dir / "box-test-probe" and ran = dir / (name ^ ".ran") in
  let start =
    if verb = "run" then under name program else [verb; name; "--"; program]
  in
  group_error dir ("box: start " ^ program ^ ": " ^ reason ^ "\n")
    (List.map (fun (from, onto) -> ["bound"; from; onto]) bindings
     @ [start @ ["mark"; ran]; ["write"; name ^ ".later"; "not reached"]]);
  contents (dir / (name ^ ".out")) "";
  contents (dir / (name ^ ".err")) "";
  List.iter (fun suffix -> absent (dir / (name ^ suffix))) [".pid"; ".status"; ".ran"; ".later"]

let bound_nowhere dir =
  ignore (probe dir);
  let before = snapshot dir in
  ok dir ["bound"; "nowhere"; "nor-here"];
  check "bound alone changed something" (snapshot dir = before);
  each ["start"; "start-blocked"; "start-full"; "start-closed"; "run"] (fun verb ->
    failed_start dir ~verb ~name:("failed-" ^ verb) ~reason:"No such file or directory"
      ["nowhere", "nor-here"])

let bound_late dir =
  let program = probe dir in
  (* The paths are looked at when the program is started, not at [bound]. *)
  group_ok dir
    [["bound"; "from"; "onto"]; ["write"; "from"; "from bytes"]; ["write"; "onto"; "onto bytes"];
     under "late" program @ ["look"; "late.seen"; "onto"]];
  exited dir "late";
  contents (dir / "late.seen") "onto: file from bytes\n"

let bound_links dir =
  ignore (probe dir);
  List.iter (fun name -> file (dir / name) "file") ["from-file"; "onto-file"];
  List.iter (fun name -> mkdir (dir / name)) ["from-dir"; "onto-dir"];
  Unix.symlink "from-file" (dir / "file-link");
  Unix.symlink "from-dir" (dir / "dir-link");
  let number = ref 0 in
  each
    [ "file-link", "onto-file"; "file-link/", "onto-file";
      "dir-link", "onto-dir"; "dir-link/", "onto-dir";
      "from-file", "file-link"; "from-file", "file-link/";
      "from-dir", "dir-link"; "from-dir", "dir-link/" ]
    (fun (from, onto) ->
      incr number;
      let name = Printf.sprintf "link-%d" !number in
      try
        failed_start dir ~verb:"run" ~name ~reason:"Too many levels of symbolic links"
          [from, onto]
      with Failure message -> failwith (from ^ " on " ^ onto ^ ": " ^ message))

let bound_kinds dir =
  ignore (probe dir);
  file (dir / "file") "file";
  mkdir (dir / "directory");
  each ["directory-on-file", ("directory", "file"); "file-on-directory", ("file", "directory")]
    (fun (name, binding) ->
      failed_start dir ~verb:"run" ~name ~reason:"Not a directory" [binding])

let bound_run dir =
  let program = probe dir in
  file (dir / "from") "from bytes";
  file (dir / "onto") "onto bytes";
  (* [run], then each other verb that starts a program. *)
  group_ok dir
    [["bound"; "from"; "onto"];
     under "ran" program @ ["look"; "ran.seen"; "onto"];
     ["start"; "started"; "--"; program; "look"; "started.seen"; "onto"];
     ["wait"; "started"; patience];
     ["start-blocked"; "blocked"; "--"; program; "look"; "blocked.seen"; "onto"];
     ["drain"; "blocked"]; ["wait"; "blocked"; patience];
     ["start-full"; "full"; "--"; program; "look"; "full.seen"; "onto"];
     ["wait"; "full"; patience];
     ["start-closed"; "closed"; "--"; program; "look"; "closed.seen"; "onto"];
     ["wait"; "closed"; patience]];
  each ["ran"; "started"; "blocked"; "full"; "closed"] (fun name ->
    exited dir name;
    contents (dir / (name ^ ".seen")) "onto: file from bytes\n")

(* The time of the start of a box that pauses, on the monotonic clock. *)
let paused dir microseconds =
  group_expect dir (WEXITED 0) [["pause"; microseconds]]

let within label elapsed low high =
  if elapsed < low * ms || elapsed >= high * ms then
    failwith (Printf.sprintf "%s took %d ms, not at least %d and less than %d"
                label (Int.div elapsed ms) low high)

let pause_time dir =
  within "pause 200000" (paused dir "200000") 200 5_000

let pause_refusals dir =
  file (dir / "kept") "before";
  let before = snapshot dir in
  each ["0"; "+1"; "10000001"; "x"; "00"; "-1"; ""; " 1"; "1_0"; "0x10"; "1.5";
        "18446744073709551617"]
    (fun microseconds ->
      let args = command [["write"; "kept"; "must not run"]; ["pause"; microseconds]] in
      let actual, _ = group_box dir args in
      check ("a wrong pause changed the fixture: " ^ microseconds) (snapshot dir = before);
      expect args (WEXITED 2) "" "box: usage: box pause MICROSECONDS\n" actual)

let pause_taken dir =
  (* With its zero read as a base this would be 65,536 microseconds. *)
  within "pause 0200000" (paused dir "0200000") 200 5_000;
  ignore (paused dir "1");
  check "the longest pause returned early" (paused dir "10000000" >= 10_000 * ms)

let modes_tree dir =
  let tree = dir / "tree" in
  mkdir ~mode:0o750 tree;
  mkdir ~mode:0o1777 (tree / "b");
  file ~mode:0o4711 (tree / "b" / "x") "";
  file ~mode:0o755 (tree / "b.txt") "";
  file ~mode:0o600 (tree / "a") "";
  file ~mode:0o000 (tree / "none") "";
  file (tree / "\195\169") "";
  Unix.symlink "a" (tree / "link");
  ok ~out:("missing absent\ntree 0750\ntree/a 0600\ntree/b 1777\ntree/b/x 4711\n"
           ^ "tree/b.txt 0755\ntree/link 0777\ntree/none 0000\ntree/\195\169 0644\n"
           ^ "tree/link 0777\ntree/a/below absent\n")
    dir ["modes"; "missing"; "tree"; "tree/link"; "tree/a/below"]

let modes_slash dir =
  mkdir ~mode:0o750 (dir / "sub");
  file ~mode:0o600 (dir / "sub" / "c") "";
  Unix.symlink "sub" (dir / "up");
  ok ~out:"sub/ 0750\nsub//c 0600\n" dir ["modes"; "sub/"];
  ok ~out:"up 0777\nup/ 0777\n" dir ["modes"; "up"; "up/"]

let modes_locked dir =
  mkdir (dir / "tree");
  file (dir / "tree" / "a") "";
  let locked = dir / "tree" / "locked" in
  mkdir locked;
  file (locked / "inside") "";
  file (dir / "tree" / "z") "";
  Unix.chmod locked 0o000;
  Fun.protect ~finally:(fun () -> Unix.chmod locked 0o755) (fun () ->
    let failure = "box: modes tree/locked: Permission denied\n" in
    each
      [ ["modes"; "tree"; "tree/a"], "tree 0755\ntree/a 0644\ntree/locked 0000\n";
        ["modes"; "tree/locked"], "tree/locked 0000\n" ]
      (fun (args, out) -> expect args (WEXITED 1) out failure (box dir args)))

let group_five_usage dir =
  file (dir / "kept") "before";
  let before = snapshot dir in
  each
    [ ["bound"], "bound FROM ONTO";
      ["bound"; "kept"], "bound FROM ONTO";
      ["bound"; "kept"; "kept"; "kept"], "bound FROM ONTO";
      ["pause"], "pause MICROSECONDS";
      ["pause"; "1"; "2"], "pause MICROSECONDS";
      ["modes"], "modes PATH..." ]
    (fun (wrong, line) ->
      let args = command [["write"; "kept"; "must not run"]; wrong] in
      let actual, _ = group_box dir args in
      check "a wrong command line changed the fixture" (snapshot dir = before);
      expect args (WEXITED 2) "" ("box: usage: box " ^ line ^ "\n") actual)

(* Group 6: "For the bootstrap's cases" in docs/box.md, one case for each row of its table.

   A program to be found is a script whose interpreter is this executable, under the name
   "box-test-which": its second line says which one of them was started, and how it ends,
   whatever path or first argument it was started with. *)
let script dir path label =
  file ~mode:0o755 path ("#!" ^ dir / "box-test-which" ^ "\n" ^ label ^ "\n")

(* A directory of [dir] that holds such a script under that name. *)
let holding dir directory name label =
  let directory = dir / directory in
  if stat directory = None then mkdir directory;
  script dir (directory / name) label;
  directory

let found label arguments =
  "from-caller\n" ^ label ^ "\n" ^ String.concat "" (List.map (Printf.sprintf "%S\n") arguments)

let which arguments =
  let path, rest =
    match arguments with path :: rest -> path, rest | [] -> failwith "no script to read"
  in
  let label = List.nth (String.split_on_char '\n' (read path)) 1 in
  print_string (found label rest);
  flush stdout;
  match label with
  | "seven" -> exit 7
  | "term" ->
      Unix.kill (Unix.getpid ()) Sys.sigterm;
      failwith "SIGTERM did not end the fixture"
  | _ -> ()

(* The stand-in "first" with a search path, and what it must give. *)
let standing dir =
  ignore (install dir "first");
  ignore (install dir "box-test-which");
  write_plan dir "first", start_plan dir "first"

let search directories = String.concat ":" directories

let exec_in_order dir =
  let plan, start = standing dir in
  let empty = dir / "empty" in
  mkdir empty;
  let second = holding dir "second-dir" "tool" "second" in
  plan ["argument one"; "argument two words"; "exec-in " ^ search [empty; second] ^ " tool"];
  start (WEXITED 0) (found "second" ["one"; "two words"; "own"; "last"]) "" ["own"; "last"];
  let first = holding dir "first-dir" "tool" "first" in
  plan ["exec-in " ^ search [first; second] ^ " tool"];
  start (WEXITED 0) (found "first" []) "" [];
  plan ["exec-in " ^ search [second; first] ^ " tool"];
  start (WEXITED 0) (found "second" []) "" []

let exec_in_passed_over dir =
  let plan, start = standing dir in
  let good = holding dir "good" "tool" "good" in
  let obstacle name make =
    let directory = dir / name in
    mkdir directory;
    make (directory / "tool");
    name, directory
  in
  let hidden = holding dir "hidden" "tool" "hidden" in
  let obstacles =
    [ obstacle "a-directory" (fun path -> mkdir path);
      obstacle "not-executable" (fun path ->
        script dir path "not executable";
        Unix.chmod path 0o644);
      obstacle "a-loop" (fun path -> Unix.symlink "tool" path);
      obstacle "a-pipe" (fun path -> Unix.mkfifo path 0o700);
      obstacle "a-link-to-nothing" (fun path -> Unix.symlink "nowhere" path);
      "not there", dir / "not-there";
      "cannot be looked at", hidden ]
  in
  Unix.chmod hidden 0o000;
  Fun.protect ~finally:(fun () -> Unix.chmod hidden 0o755) (fun () ->
    each obstacles (fun (what, directory) ->
      plan ["exec-in " ^ search [directory; good] ^ " tool"];
      try start (WEXITED 0) (found "good" []) "" []
      with Failure message -> failwith (what ^ ": " ^ message)))

let exec_in_names dir =
  let plan, start = standing dir in
  (* A link to a program is followed, and taken before a later directory. *)
  let real = holding dir "real" "program" "linked" in
  let linked = dir / "linked-dir" in
  mkdir linked;
  Unix.symlink (real / "program") (linked / "tool");
  let later = holding dir "later" "tool" "later" in
  plan ["exec-in " ^ search [linked; later] ^ " tool"];
  start (WEXITED 0) (found "linked" []) "" [];
  (* A space is of the name. *)
  let spaced = holding dir "spaced" "my tool" "spaced" in
  ignore (holding dir "spaced" "my" "cut");
  plan ["exec-in " ^ spaced ^ " my tool"];
  start (WEXITED 0) (found "spaced" []) "" []

let exec_in_failures dir =
  let plan, start = standing dir in
  let one = dir / "one" and two = dir / "two" in
  mkdir one;
  mkdir two;
  let paths = search [one; two] in
  plan ["exec-in " ^ paths ^ " tool"];
  start (WEXITED 125) "" ("first: exec-in tool: not found in " ^ paths ^ "\n") [];
  (* What is found and is no program fails, and no later one is tried. *)
  file ~mode:0o755 (one / "tool") "no program\n";
  script dir (two / "tool") "good";
  let status, out, err = run ~cwd:dir (dir / "first") [] in
  expect ["first"] (WEXITED 125) "" err (status, out, err);
  let path = one / "tool" in
  let names_path line =
    let n = String.length path in
    let rec from i = i + n <= String.length line && (String.sub line i n = path || from (i + 1)) in
    from 0
  in
  check ("a file that is no program: " ^ err)
    (match String.split_on_char '\n' err with
     | [line; ""] ->
         String.starts_with ~prefix:"first: " line
         && String.ends_with ~suffix:": Exec format error" line && names_path line
     | _ -> false)

let run_in dir =
  let plan, start = standing dir in
  let empty = dir / "empty" in
  mkdir empty;
  let good = holding dir "good" "tool" "good" in
  let later = holding dir "later" "tool" "later" in
  plan ["argument added"; "run-in " ^ search [empty; good; later] ^ " tool"; "say after";
        "exit 0"];
  start (WEXITED 0) (found "good" ["added"; "own"]) "after\n" ["own"];
  each ["seven", 7; "term", 143] (fun (label, status) ->
    let directory = holding dir label "tool" label in
    plan ["run-in " ^ directory ^ " tool"; "say too late"; "mark " ^ dir / "after"; "exit 0"];
    start (WEXITED status) (found label []) "" [];
    absent (dir / "after"));
  plan ["run-in " ^ empty ^ " tool"; "mark " ^ dir / "after"; "exit 0"];
  start (WEXITED 125) "" ("first: run-in tool: not found in " ^ empty ^ "\n") [];
  absent (dir / "after")

let tree_with dir name inside bytes =
  mkdir (dir / name);
  file (dir / name / inside) bytes

let holds path inside bytes =
  kind_mode S_DIR 0o755 path;
  check (path ^ " holds something else") (entries path = [inside]);
  contents (path / inside) bytes

let exchange dir =
  let plan, start = standing dir in
  let exchanged a b =
    plan ["exchange " ^ a ^ " " ^ b; "say after"; "exit 0"];
    start (WEXITED 0) "" "after\n" []
  in
  tree_with dir "a" "of-a" "from a";
  tree_with dir "b" "of-b" "from b";
  exchanged (dir / "a") (dir / "b");
  holds (dir / "a") "of-b" "from b";
  holds (dir / "b") "of-a" "from a";
  (* A link at a last name is exchanged itself, with and without a "/" after it. *)
  tree_with dir "target" "of-target" "kept";
  tree_with dir "other" "of-other" "other";
  Unix.symlink "target" (dir / "link");
  exchanged (dir / "link") (dir / "other");
  holds (dir / "link") "of-other" "other";
  text "the link after the exchange" "target" (Unix.readlink (dir / "other"));
  exchanged (dir / "link/") (dir / "other/");
  holds (dir / "other") "of-other" "other";
  text "the link exchanged back" "target" (Unix.readlink (dir / "link"));
  holds (dir / "target") "of-target" "kept";
  (* A "/" at the end of B alone, a link there. *)
  exchanged (dir / "a/") (dir / "link/");
  holds (dir / "link") "of-b" "from b";
  text "the link as B" "target" (Unix.readlink (dir / "a"));
  holds (dir / "target") "of-target" "kept";
  (* B is the rest of the line. *)
  file (dir / "x") "x";
  file (dir / "y z") "y z";
  file (dir / "y") "not this one";
  exchanged (dir / "x") (dir / "y z");
  contents (dir / "x") "y z";
  contents (dir / "y z") "x";
  contents (dir / "y") "not this one"

let exchange_missing dir =
  let plan, start = standing dir in
  file (dir / "there") "stays";
  let missing = dir / "nothing" in
  each [missing, dir / "there"; dir / "there", missing] (fun (a, b) ->
    plan ["exchange " ^ a ^ " " ^ b; "mark " ^ dir / "after"; "exit 0"];
    start (WEXITED 125) "" ("first: exchange " ^ a ^ ": No such file or directory\n") [];
    contents (dir / "there") "stays";
    absent missing;
    absent (dir / "after"))

let signal_parent dir =
  let program = probe dir in
  let first = install dir "first" and second = install dir "second" in
  (* The box runs "second", which runs "first" and waits for it: "second" is the parent. The
     box ends only when "first", which outlives its parent, has ended too. *)
  each ["SIGKILL"; "SIGTERM"] (fun signal ->
    let mine what = signal ^ "-" ^ what in
    write_plan dir "second" ["run " ^ first; "mark " ^ dir / mine "survived"; "exit 0"];
    write_plan dir "first"
      ["pid " ^ dir / mine "pid"; "signal-parent " ^ signal; "say went on";
       "mark " ^ dir / mine "after"; "exit 0"];
    group_ok dir
      [["run"; mine "parent"; patience; "--"; second];
       ["run"; mine "observer"; patience; "--"; program; "gone"; mine "pid"]];
    contents (dir / mine "parent.status") ("signaled " ^ signal ^ "\n");
    contents (dir / mine "parent.err") "went on\n";
    contents (dir / mine "observer.status") "exited 0\n";
    contents (dir / mine "after") "";
    absent (dir / mine "survived"))

let group_six_refusals dir =
  ignore (install dir "first");
  let path = dir / "not-created" in
  let program = "not directories, a space and a name" and paths = "not two paths" in
  let ends line = [line] and goes_on line = [line; "exit 0"] in
  let terminal = "a line after the last exec or exit" in
  let neither = "the plan ends with neither exec nor exit" in
  each
    ([ 2, program, ends "exec-in relative tool";
       2, program, ends "exec-in /usr:relative tool";
       2, program, ends "exec-in /usr::/bin tool";
       2, program, ends "exec-in /usr: tool";
       2, program, ends "exec-in :/usr tool";
       2, program, ends "exec-in /usr some/tool";
       2, program, ends "exec-in /usr";
       2, paths, goes_on "exchange relative /b";
       2, paths, goes_on "exchange /a relative";
       2, paths, goes_on "exchange /a";
       2, "unknown signal: SIGINT", goes_on "signal-parent SIGINT";
       3, terminal, ["exec-in /usr tool"; "say too late"];
       2, neither, ["run-in /usr tool"] ]
     @ List.map (fun line -> 2, program, goes_on ("run-in " ^ line))
         ["relative tool"; "/usr:relative tool"; "/usr::/bin tool"; "/usr some/tool"; "/usr"])
    (fun (line, reason, lines) ->
      write_plan dir "first" (("mark " ^ path) :: lines);
      (try
         start_plan dir "first" (WEXITED 125) ""
           (Printf.sprintf "first: first.plan:%d: %s\n" line reason) []
       with Failure message -> failwith (String.concat " / " lines ^ ": " ^ message));
      absent path)

(* "For the package manager's cases" in docs/box.md. Use the same subreaper
   for these commands, including those expected to fail with a live child. *)
let package_mask dir =
  let program = probe dir in
  let stand_in = install dir "first" in
  write_plan dir "first" ["argument create"; "run " ^ program; "exit 0"];
  let start name mode =
    [["mask"; mode]; ["start"; name; "--"; program; "create"; name ^ ".file"];
     ["wait"; name; patience]]
  in
  group_ok ~mask:0o027 dir
    ([under "before-mask" program @ ["create"; "before-mask.file"]]
     @ start "all-masked" "777"
     @ [["write"; "box-file"; "kept"]; ["mkdir"; "box-directory"];
        ["start-blocked"; "blocked"; "--"; program; "create"; "blocked.file"];
        ["drain"; "blocked"]; ["wait"; "blocked"; patience];
        ["start-full"; "full"; "--"; program; "create"; "full.file"];
        ["wait"; "full"; patience];
        ["start-closed"; "closed"; "--"; program; "create"; "closed.file"];
        ["wait"; "closed"; patience];
        under "ran" program @ ["create"; "ran.file"];
        under "nested" stand_in @ ["nested.file"];
        ["mask"; "1007"]; under "four-digits" program @ ["create"; "four-digits.file"]]
     @ start "unmasked" "000");
  each
    ["before-mask", 0o640; "all-masked", 0o000; "blocked", 0o000; "full", 0o000;
     "closed", 0o000; "ran", 0o000; "nested", 0o000; "four-digits", 0o660;
     "unmasked", 0o666]
    (fun (name, mode) ->
      exited dir name;
      contents (dir / (name ^ ".out")) "";
      let pid = read (dir / (name ^ ".pid")) in
      check (name ^ ".pid is not a positive number with a line feed")
        (match int_of_string_opt (String.trim pid) with
         | Some number -> number > 0 && pid = Printf.sprintf "%d\n" number
         | None -> false);
      kind_mode S_REG 0o644 (dir / (name ^ ".pid"));
      kind_mode S_REG mode (dir / (name ^ ".file")));
  contents (dir / "box-file") "kept";
  kind_mode S_DIR 0o755 (dir / "box-directory");
  let result, _ = managed ~mask:0o027 ~cwd:dir stand_in ["from-plan"] in
  expect ["first"; "from-plan"] (WEXITED 0) "" "" result;
  contents ~mode:0o640 (dir / "from-plan") "";
  (* Another start of the box has only its caller's mask. *)
  group_ok ~mask:0o027 dir [under "next-box" program @ ["create"; "next-box.file"]];
  exited dir "next-box";
  contents ~mode:0o640 (dir / "next-box.file") ""

let package_start_full dir =
  let program = probe dir in
  group_ok dir
    [["start-full"; "full"; "--"; program; "write-failing-output"; "full"];
     ["wait"; "full"; patience]];
  contents (dir / "full.status") "exited 0\n";
  contents (dir / "full.out") "";
  contents (dir / "full.err") "No space left on device\nNo space left on device\n"

let package_start_closed dir =
  let program = probe dir in
  let launcher = install dir "box-test-sigpipe" in
  let verbs =
    [["start-closed"; "closed"; "--"; program; "write-failing-output"; "closed"];
     ["wait"; "closed"; patience];
     ["start-closed"; "ignores"; "--"; program; "write-failing-output"; "ignore"];
     ["wait"; "ignores"; patience];
     ["start"; "plain"; "--"; program; "sigpipe-inherited"]; ["wait"; "plain"; patience];
     ["start-blocked"; "blocked"; "--"; program; "sigpipe-inherited"];
     ["drain"; "blocked"]; ["wait"; "blocked"; patience];
     ["start-full"; "full"; "--"; program; "sigpipe-inherited"]; ["wait"; "full"; patience];
     under "ran" program @ ["sigpipe-inherited"]]
  in
  let args = (dir / "box") :: command verbs in
  let result, _ = managed ~cwd:dir launcher args in
  expect args (WEXITED 0) "" "" result;
  contents (dir / "closed.status") "signaled SIGPIPE\n";
  contents (dir / "closed.out") "";
  contents (dir / "closed.err") "";
  contents (dir / "ignores.status") "exited 0\n";
  contents (dir / "ignores.out") "";
  contents (dir / "ignores.err") "Broken pipe\nBroken pipe\n";
  each ["plain"; "blocked"; "full"; "ran"] (fun name ->
    contents (dir / (name ^ ".err")) "";
    contents (dir / (name ^ ".status")) "exited 0\n";
    contents (dir / (name ^ ".out")) "")

let package_start_refusals dir =
  let program = probe dir in
  each ["start-full"; "start-closed"] (fun verb ->
    let missing = dir / "no-executable" in
    group_error dir ("box: start " ^ missing ^ ": No such file or directory\n")
      [[verb; verb; "--"; missing]];
    contents (dir / (verb ^ ".out")) "";
    contents (dir / (verb ^ ".err")) "";
    absent (dir / (verb ^ ".pid"));
    absent (dir / (verb ^ ".status"));
    each [".pid"; ".out"; ".err"; ".status"] (fun suffix ->
      let name = verb ^ "-taken" ^ suffix in
      file (dir / (name ^ suffix)) "existing";
      let before = snapshot dir in
      group_error dir ("box: start " ^ name ^ suffix ^ ": File exists\n")
        [[verb; name; "--"; program; "mark"; "unexpected"]];
      check ("colliding output created files: " ^ name) (snapshot dir = before)))

let full_unavailable dir =
  (* Keep /dev/null available, but make /dev/full absent in a private root. *)
  let root = dir / "root" in
  mkdir root;
  mkdir (root / "dev");
  file (root / "dev/null") "";
  let launcher = install dir "box-test-no-full" in
  let args = ["start-full"; "unavailable"; "--"; "./no-executable"] in
  let result, _ = managed ~cwd:dir launcher (root :: args) in
  each
    [(fun () -> expect args (WEXITED 1) "" "box: start /dev/full: No such file or directory\n" result);
     (fun () -> contents (root / "unavailable.out") "");
     (fun () -> contents (root / "unavailable.err") "");
     (fun () -> absent (root / "unavailable.pid"));
     (fun () -> absent (root / "unavailable.status"))]
    (fun verify -> verify ())

let package_process_verbs dir =
  let program = probe dir in
  each ["start-full"; "start-closed"] (fun verb ->
    let hold name =
      [[verb; name; "--"; program; "hold"; name ^ ".ready"];
       ["await-file"; name ^ ".ready"; patience]]
    in
    let name = verb ^ "-signal" in
    group_ok dir (hold name @ [["signal"; name; "SIGTERM"]; ["wait"; name; patience]]);
    contents (dir / (name ^ ".status")) "signaled SIGTERM\n";
    contents (dir / (name ^ ".out")) "";
    contents (dir / (name ^ ".err")) "";
    let name = verb ^ "-drain" in
    group_error dir ("box: drain " ^ name ^ ": Invalid argument\n")
      (hold name @ [["drain"; name]]);
    let name = verb ^ "-await" in
    group_error dir ("box: await-blocked " ^ name ^ ": not blocked after " ^ short ^ " ms\n")
      (hold name @ [["await-blocked"; name; short]]))

let package_usage dir =
  let before = snapshot dir in
  let starts verb =
    List.map (fun arguments -> verb :: arguments, verb ^ " NAME -- PROGRAM ARGUMENT...")
      [[]; ["named"]; ["named"; "--"]; ["named"; "./no-executable"]]
  in
  each
    (List.map (fun arguments -> "mask" :: arguments, "mask MODE")
       [[]; ["000"; "000"]; [""]; ["77"]; ["00777"]; ["788"]; ["+77"]; ["-77"]]
     @ starts "start-full" @ starts "start-closed")
    (fun (wrong, usage) ->
      let args = command [["write"; "unexpected"; "must not run"]; wrong] in
      let actual, _ = group_box dir args in
      expect args (WEXITED 2) "" ("box: usage: box " ^ usage ^ "\n") actual;
      check "a malformed command changed files" (snapshot dir = before))

(* Group 7: the plan line "arguments" ("For group 5 of the engine's cases" in docs/box.md). *)

(* The stand-in "first", the program that prints what it is given, and how both are used. *)
let recording dir =
  ignore (install dir "first");
  let receiver = install dir "box-test-arguments" in
  receiver, write_plan dir "first", start_plan dir "first"

let given arguments =
  "from-caller\n" ^ String.concat "" (List.map (Printf.sprintf "%S\n") arguments)

let arguments_record dir =
  let receiver, plan, start = recording dir in
  (* The whole value of the line is the path, spaces included. *)
  let record = dir / "the  record " in
  let own = ["one"; ""; "two words"] in
  (* The "argument" lines before and after are for the program of "exec" alone. *)
  plan ["argument added before"; "arguments " ^ record; "argument added after"; "exec " ^ receiver];
  start (WEXITED 0) (given ("added before" :: "added after" :: own)) "" own;
  text "three lines" "one\n\ntwo words\n" (read record);
  plan ["argument added"; "arguments " ^ record; "exec " ^ receiver];
  start (WEXITED 0) (given ("added" :: own)) "" own;
  text "two starts, six lines" "one\n\ntwo words\none\n\ntwo words\n" (read record);
  absent (dir / "the  record")

let arguments_as_given dir =
  let _, plan, start = recording dir in
  let record = dir / "record" in
  file record "already there\n";
  plan ["arguments " ^ record; "exit 0"];
  start (WEXITED 0) "" "" [];
  text "no argument adds nothing" "already there\n" (read record);
  start (WEXITED 0) "" "" ["a\nb"; "\\n"; " spaced "; "; "; "%s"; ""];
  text "each argument as it is" "already there\na\nb\n\\n\n spaced \n; \n%s\n\n" (read record);
  let empty = dir / "empty" in
  plan ["arguments " ^ empty; "exit 0"];
  start (WEXITED 0) "" "" [];
  text "no argument creates an empty file" "" (read empty);
  (* Another stand-in records to the same file. *)
  ignore (install dir "second");
  write_plan dir "second" ["arguments " ^ record; "exit 0"];
  file record "";
  plan ["arguments " ^ record; "exit 0"];
  start (WEXITED 0) "" "" ["from first"];
  start_plan dir "second" (WEXITED 0) "" "" ["from second"; "and again"];
  text "two stand-ins, one file" "from first\nfrom second\nand again\n" (read record)

(* The lines of one start are one write: seen by the tracer. *)
let arguments_one_write dir =
  let _, plan, _ = recording dir in
  let record = dir / "record" and trace = dir / "record.trace" in
  file record "before\n";
  plan ["arguments " ^ record; "say after"; "exit 0"];
  let tracer = install dir "box-test-trace" in
  let args = [trace; dir / "first"; "one"; "two"; "three"] in
  let result, _ = managed ~cwd:dir tracer args in
  expect args (WEXITED 0) "" "after\n" result;
  text "the record" "before\none\ntwo\nthree\n" (read record);
  let on_record (call : Reader.call) =
    (call.name = "write" || call.name = "writev")
    && List.exists (function
         | Reader.Descriptor (_, Some path) -> path = record
         | _ -> false) call.arguments
  in
  match List.filter on_record (Reader.calls (Reader.read trace) "0") with
  | [call] ->
      check "the one write does not hold the three lines" (call.returned = Some (Value 14L))
  | calls -> failwith (Printf.sprintf "%d writes to the record, not one" (List.length calls))

let arguments_in_blocks dir =
  let receiver, plan, start = recording dir in
  let record = dir / "record" and there = dir / "there" and missing = dir / "missing" in
  file there "";
  each
    [ "when-argument", "when-argument yes", "yes", "no";
      "when-file", "when-file " ^ there, "x", "";
      "once", "once " ^ dir / "once", "x", "" ]
    (fun (what, opening, argument, _) ->
      plan [opening; "arguments " ^ record; "end"; "exit 0"];
      start (WEXITED 0) "" "" [argument];
      text (what ^ " met") (argument ^ "\n") (read record);
      Unix.unlink record);
  (* Blocks that are not met: nothing is created. [once] was met by the start above. *)
  each
    [ "when-argument yes"; "when-file " ^ missing; "once " ^ dir / "once" ]
    (fun opening ->
      plan ["argument added"; opening; "arguments " ^ record; "end"; "exec " ^ receiver];
      start (WEXITED 0) (given ["added"; "no"]) "" ["no"];
      absent record)

let arguments_failures dir =
  let _, plan, start = recording dir in
  mkdir (dir / "directory");
  each
    [ dir / "directory", "Is a directory";
      dir / "not-there" / "record", "No such file or directory";
      "/dev/full", "No space left on device" ]
    (fun (path, reason) ->
      plan ["say before"; "arguments " ^ path; "mark " ^ dir / "after"; "exit 0"];
      start (WEXITED 125) "" ("before\nfirst: arguments " ^ path ^ ": " ^ reason ^ "\n") ["one"];
      absent (dir / "after"));
  absent (dir / "not-there")

let arguments_refused dir =
  let _, plan, start = recording dir in
  let before = dir / "before" in
  each
    [ 2, ["mark " ^ before; "arguments record"; "exit 0"];
      3, ["mark " ^ before; "when-argument never"; "arguments record"; "end"; "exit 0"] ]
    (fun (line, lines) ->
      plan lines;
      start (WEXITED 125) ""
        (Printf.sprintf "first: first.plan:%d: not an absolute path\n" line) ["one"];
      absent before;
      absent (dir / "record"))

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
      "the stand-in: checks the whole plan before running a line", validate_plan;
      "several verbs: order, failure and separators", several_verbs;
      "start and wait: files, exit, signal, deadline and cleanup", start_and_wait;
      "start, wait, signal, await-blocked and drain refusals", start_refusals;
      "start-blocked, await-blocked and drain", blocked_output;
      "await-file met and not met", await_file;
      "limit-address-space", limit_address_space;
      "resize, replace and alive", resize_replace_alive;
      "the plan lines that wait and write", group_plan;
      "refusals of plan lines that wait and write", group_plan_refusals;
      "write-bytes: every byte and empty input", write_bytes;
      "append-bytes: a million appends and empty input", append_bytes;
      "patch: overwrites, boundaries and refusals", patch_bytes;
      "byte commands refuse wrong hex and offset arguments", bytes_usage;
      "limit-data: allocation refused and scope of the limit", limit_data;
       "mask: child modes, scope, last mask and box files", package_mask;
       "start-full: stdout is /dev/full and writes fail", package_start_full;
       "start-closed: SIGPIPE reset, default death and ignored error", package_start_closed;
       "start-full and start-closed: failed exec and file collisions", package_start_refusals;
       "start-full: /dev/full cannot be opened", full_unavailable;
       "start-full and start-closed: signal, wait, drain and await-blocked", package_process_verbs;
       "mask, start-full and start-closed: wrong command lines", package_usage;
      "bound: a program reads FROM at ONTO, and the box reads ONTO", bound_reads;
      "bound: two bindings in one start", bound_two;
      "bound: a device on a regular file", bound_device;
      "bound: alone with paths where nothing is, and a start that then fails", bound_nowhere;
      "bound: the paths are looked at when a program is started", bound_late;
      "bound: a link as FROM or as ONTO", bound_links;
      "bound: a directory on a file, and a file on a directory", bound_kinds;
      "bound: run, and each other start, under a binding", bound_run;
      "pause: 200000 takes its time", pause_time;
      "pause: a wrong argument, and nothing was done", pause_refusals;
      "pause: 0200000 and both ends of the range are taken", pause_taken;
      "modes: each mode, a link and a missing path", modes_tree;
      "modes: a path given with its slash", modes_slash;
      "modes: a directory without rights", modes_locked;
      "bound, pause and modes: wrong counts of arguments", group_five_usage;
      "exec-in: the first directory that has it, and the argument lines", exec_in_order;
      "exec-in: what is passed over", exec_in_passed_over;
      "exec-in: a link followed, a name with a space", exec_in_names;
      "exec-in: not found, and a file that is no program", exec_in_failures;
      "run-in: goes on, the statuses, not found", run_in;
      "exchange: directories, links, a slash, a space", exchange;
      "exchange: a path where nothing is", exchange_missing;
      "signal-parent: a parent that waits, ended by each signal", signal_parent;
      "refused plans of exec-in, run-in, exchange and signal-parent", group_six_refusals;
      "arguments: those of the start, in order, and not the argument lines", arguments_record;
      "arguments: as they are, none, and two stand-ins to one file", arguments_as_given;
      "arguments: one write for one start", arguments_one_write;
      "arguments: inside a block, met and not met", arguments_in_blocks;
      "arguments: a call that fails", arguments_failures;
      "arguments: a relative path refuses the plan", arguments_refused
 ];
  Printf.printf "%d passed, %d failed\n%!" !passed !failed;
  if !failed <> 0 then exit 1

let () =
  match Filename.basename Sys.argv.(0) with
  | "box-test-arguments" ->
      print_endline (Sys.getenv "BOX_TEST_MARK");
      for i = 1 to Array.length Sys.argv - 1 do
        Printf.printf "%S\n" Sys.argv.(i)
      done
  | "box-test-probe" -> fixture (List.tl (Array.to_list Sys.argv))
  | "box-test-trace" ->
      (match List.tl (Array.to_list Sys.argv) with
       | output :: program :: arguments ->
           exit (Engine.run ~output ~calls:(Some ["wait4"; "write"; "writev"]) ~bytes:0
                   ~rules:[] ~control:None ~program ~arguments)
       | _ -> failwith "missing trace fixture arguments")
  | "box-test-which" -> which (List.tl (Array.to_list Sys.argv))
  | "box-test-sigpipe" ->
      Sys.set_signal Sys.sigpipe Signal_ignore;
      ignore (Unix.sigprocmask SIG_BLOCK [Sys.sigpipe]);
      let args = Array.sub Sys.argv 1 (Array.length Sys.argv - 1) in
      Unix.execve args.(0) args (Unix.environment ())
  | "box-test-no-full" ->
      let root = Sys.argv.(1) in
      private_bind "/dev/null" (root / "dev/null");
      Unix.chroot root;
      Unix.chdir "/";
      let args = Array.sub Sys.argv 1 (Array.length Sys.argv - 1) in
      args.(0) <- "box";
      exit (Box_main.main args)
  | "box" | "first" | "second" -> exit (Box_main.main Sys.argv)
  | _ -> suite ()
