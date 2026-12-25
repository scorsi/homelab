(* The frame, by its interface: what it removes of a work directory and what it leaves, and what
   its exception prints. Everything is made under the current directory. *)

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
  assert (Suite.main [ suite ] [ "s"; work ] = 0);
  assert (absent work)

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
    removed "closed" (fun directory ->
      let outer = Filename.concat directory "outer" in
      Unix.mkdir outer 0o700;
      Unix.mkdir (outer ^ "/inner") 0o700;
      write (outer ^ "/inner/file");
      Unix.chmod (outer ^ "/inner") 0;
      Unix.chmod outer 0));
  case "a link is removed and what it names is untouched" (fun () ->
    let outside = Filename.concat here "outside" in
    Unix.mkdir outside 0o700;
    write (outside ^ "/file");
    Unix.chmod outside 0o500;
    removed "linked" (fun directory ->
      Unix.symlink outside (Filename.concat directory "to-directory");
      Unix.symlink (outside ^ "/file") (Filename.concat directory "to-file"));
    let mode = (Unix.lstat outside).st_perm in
    (* Given back, so that whoever clears the directory of the test can remove the file. *)
    Unix.chmod outside 0o700;
    assert (mode = 0o500);
    assert (Suite.entries outside = [ "file" ]));
  case "the exception of the frame prints its reason" (fun () ->
    assert (Printexc.to_string (Suite.Failed "the reason") = "the reason");
    match Suite.fail ~expected:"a" ~seen:"b" ~evidence:"/e" with
    | _ -> assert false
    | exception (Suite.Failed reason as error) ->
        assert (reason = "expected a, saw b; evidence: /e");
        assert (Printexc.to_string error = reason));
  Printf.printf "%d passed, %d failed\n%!" (!count - !failures) !failures;
  if !failures > 0 then exit 1
