(* The frame, by its interface: what it removes of a work directory and what it leaves, and what
   its exception prints. Everything is made under the current directory. *)

(* The stub of the suite `passes`: a user and a mount namespace of the caller, which has one
   thread, and a directory bound on another there. *)
external private_bind : string -> string -> unit = "hlab_passes_private_bind"

let failures = ref 0
let count = ref 0

let case name check =
  incr count;
  match check () with
  | () -> Printf.printf "PASS %s\n%!" name
  | exception error ->
      incr failures;
      Printf.printf "FAIL %s\n%!" name;
      Printf.eprintf "%s: %s\n%!" name (Printexc.to_string error)

let here = Sys.getcwd ()
let write path = Out_channel.with_open_bin path (fun channel -> output_string channel "x")

let absent path =
  match Unix.lstat path with
  | _ -> false
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> true

(* Run one case that fills its directory, as `checks` would; WORK is then gone. *)
let removed name fill =
  let work = Filename.concat here name in
  let suite : Suite.t =
    { name = "s"; arguments = [];
      cases = fun _ -> [ { Suite.name = "fill"; run = fun ~shared:_ directory -> fill directory } ] }
  in
  assert (Suite.main [ suite, 1 ] [ "s"; work ] = 0);
  assert (absent work)

let give_back path = try Unix.chmod path 0o700 with Unix.Unix_error (Unix.ENOENT, _, _) -> ()

(* [run] with the two standard streams in the files [out] and [err]. *)
let captured ~out ~err run =
  let redirect path stream =
    let saved = Unix.dup stream in
    let file = Unix.openfile path [ O_WRONLY; O_CREAT; O_TRUNC ] 0o600 in
    Unix.dup2 file stream;
    Unix.close file;
    saved
  in
  let restore saved stream =
    Unix.dup2 saved stream;
    Unix.close saved
  in
  flush stdout;
  flush stderr;
  let saved_out = redirect out Unix.stdout in
  let saved_err = redirect err Unix.stderr in
  Fun.protect run ~finally:(fun () ->
    flush stdout;
    flush stderr;
    restore saved_out Unix.stdout;
    restore saved_err Unix.stderr)

(* The status of a process that runs one case which binds [bound] on a directory of its own,
   and whose standard error goes to [log]. The mount ends with the process. *)
let remove_with_mount ~bound ~work ~log =
  let run ~shared:_ directory =
    let target = Filename.concat directory "outer/mounted-on" in
    Unix.mkdir (Filename.dirname target) 0o700;
    Unix.mkdir target 0o700;
    private_bind bound target
  in
  let suite : Suite.t =
    { name = "s"; arguments = []; cases = fun _ -> [ { Suite.name = "mount"; run } ] }
  in
  flush stdout;
  flush stderr;
  match Unix.fork () with
  | 0 ->
      (* The child never returns to the cases of the test. *)
      (try
         let out = Unix.openfile log [ O_WRONLY; O_CREAT; O_TRUNC ] 0o600 in
         Unix.dup2 out Unix.stderr;
         exit (Suite.main [ suite, 1 ] [ "s"; work ])
       with _ -> exit 99)
  | child -> snd (Unix.waitpid [] child)

(* Below [directory], [levels] directories of the same name, each with a file: by relative
   names, since the whole path is longer than the system takes. *)
let deepen directory name levels =
  Sys.chdir directory;
  Fun.protect ~finally:(fun () -> Sys.chdir here) (fun () ->
    for _ = 1 to levels do
      Unix.mkdir name 0o700;
      write "file";
      Sys.chdir name
    done)

let () =
  case "a tree deeper than 4095 bytes of path is removed" (fun () ->
    removed "long" (fun directory ->
      let name = String.make 200 'n' in
      assert (30 * String.length name > 4095);
      deepen directory name 30));
  case "a tree of more levels than descriptors are allowed is removed" (fun () ->
    removed "levels" (fun directory -> deepen directory "d" 3000));
  case "directories with many entries and several children are removed" (fun () ->
    removed "wide" (fun directory ->
      for i = 1 to 600 do
        let child = Filename.concat directory (string_of_int i) in
        if i mod 3 = 0 then begin
          Unix.mkdir child 0o700;
          Unix.mkdir (child ^ "/inner") 0o700;
          write (child ^ "/inner/file")
        end else write child
      done));
  case "a directory of mode 000 is removed" (fun () ->
    let closed = ref [] in
    (* Should the removal fail, the rights are given back: whoever clears the directory of the
       test needs them. The outer directory comes first. *)
    Fun.protect ~finally:(fun () -> List.iter give_back (List.rev !closed)) (fun () ->
      removed "closed" (fun directory ->
        let make path =
          Unix.mkdir path 0o700;
          write (path ^ "/file");
          path
        in
        let close mode path =
          Unix.chmod path mode;
          closed := path :: !closed
        in
        let outer = make (Filename.concat directory "outer") in
        close 0 (make (outer ^ "/inner"));
        close 0 outer;
        List.iter (fun mode -> close mode (make (directory ^ "/" ^ string_of_int mode)))
          [ 0o100; 0o200; 0o300; 0o400; 0o500; 0o600 ])));
  case "a link is removed and what it names is untouched" (fun () ->
    let outside = Filename.concat here "outside" in
    Unix.mkdir outside 0o700;
    write (outside ^ "/file");
    Fun.protect ~finally:(fun () -> give_back outside) (fun () ->
      Unix.chmod outside 0o500;
      removed "linked" (fun directory ->
        Unix.symlink outside (Filename.concat directory "to-directory");
        Unix.symlink (outside ^ "/file") (Filename.concat directory "to-file"));
      assert ((Unix.lstat outside).st_perm = 0o500);
      assert (Suite.entries outside = [ "file" ])));
  case "the removal crosses no mount" (fun () ->
    let bound = Filename.concat here "bound"
    and work = Filename.concat here "mounted"
    and log = Filename.concat here "mounted.log" in
    (* What is bound holds files of this test alone: a removal that crossed would take them. *)
    Unix.mkdir bound 0o700;
    write (bound ^ "/file");
    Unix.mkdir (bound ^ "/below") 0o700;
    write (bound ^ "/below/file");
    Fun.protect ~finally:(fun () -> give_back bound) (fun () ->
      Unix.chmod bound 0o500;
      let status = remove_with_mount ~bound ~work ~log in
      let message = In_channel.with_open_bin log In_channel.input_all in
      let held = List.sort compare (Suite.entries bound) in
      let mode = (Unix.lstat bound).st_perm in
      if held <> [ "below"; "file" ] || mode <> 0o500
         || Suite.entries (bound ^ "/below") <> [ "file" ] then
        failwith (Printf.sprintf "the bound directory holds [%s], mode %o; the frame said: %s"
                    (String.concat " " held) mode message);
      assert (status = Unix.WEXITED 1);
      let expected =
        "checks: cannot remove the work directory: openat2 " ^ work
        ^ "/mount/outer/mounted-on: Invalid cross-device link\nevidence: " ^ work ^ "\n"
      in
      if message <> expected then failwith ("the frame said: " ^ message)));
  case "a suite that runs no case fails" (fun () ->
    let work = Filename.concat here "empty"
    and out = Filename.concat here "empty.out"
    and err = Filename.concat here "empty.err" in
    let suite : Suite.t = { name = "s"; arguments = []; cases = fun _ -> [] } in
    let read path = In_channel.with_open_bin path In_channel.input_all in
    let status = captured ~out ~err (fun () -> Suite.main [ suite, 1 ] [ "s"; work ]) in
    assert (status = 1);
    assert (read out = "0 passed, 0 failed\n");
    assert (read err = "checks: s ran no case\n");
    assert (absent work);
    (* A name that is chosen is no case of it: the command line is wrong. *)
    let status = captured ~out ~err (fun () -> Suite.main [ suite, 1 ] [ "s"; work; "c" ]) in
    assert (status = 2);
    assert (read out = "");
    assert (absent work));
  case "a suite that has not the number of its table fails whole" (fun () ->
    let work = Filename.concat here "counted"
    and out = Filename.concat here "counted.out"
    and err = Filename.concat here "counted.err" in
    let ran = ref false in
    let run ~shared:_ _ = ran := true in
    let suite : Suite.t =
      { name = "s"; arguments = [];
        cases = fun _ -> [ { Suite.name = "a"; run }; { Suite.name = "b"; run } ] }
    in
    let read path = In_channel.with_open_bin path In_channel.input_all in
    (* A case less than the table says, then a case more. *)
    List.iter (fun number ->
      List.iter (fun chosen ->
        let status =
          captured ~out ~err (fun () -> Suite.main [ suite, number ] ([ "s"; work ] @ chosen))
        in
        assert (status = 1);
        assert (read out = "");
        (* The whole of standard error: there is no line `evidence: WORK` either. *)
        let line = Printf.sprintf "checks: s has 2 cases, and its table says %d\n" number in
        if read err <> line then
          failwith ("no line evidence: WORK either; the frame said: " ^ read err);
        if not (absent work) then failwith "WORK is not there after";
        assert (not !ran))
        [ []; [ "a" ] ])
      [ 3; 1 ]);
  case "the exception of the frame prints its reason" (fun () ->
    assert (Printexc.to_string (Suite.Failed "the reason") = "the reason");
    match Suite.fail ~expected:"a" ~seen:"b" ~evidence:"/e" with
    | _ -> assert false
    | exception (Suite.Failed reason as error) ->
        assert (reason = "expected a, saw b; evidence: /e");
        assert (Printexc.to_string error = reason));
  Printf.printf "%d passed, %d failed\n%!" (!count - !failures) !failures;
  if !failures > 0 then exit 1
