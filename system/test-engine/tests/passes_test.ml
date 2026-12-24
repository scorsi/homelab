open Test_support
open Test_passes
open Vector_support

let result_ok = function
  | Ok value -> value
  | Error (code, message) -> failwith (code ^ ": " ^ message)

let error expected_code expected_text = function
  | Error (code, message) -> text expected_code code; text expected_text message
  | Ok _ -> failwith ("expected " ^ expected_code ^ ": " ^ expected_text)

let sorted_names path = List.sort String.compare (directory_names path)
let store_path directory = directory / "store"
let index_path directory = directory / "passes"
let format = "test-engine-pass-index 1\n"
let key_from_hex hex = Option.get (Test_key.of_hex hex)
let key = key_from_hex (String.make 64 '1')
let other_key = key_from_hex ("11" ^ String.make 62 '2')
let entries directory = index_path directory / "entries"
let shard directory key = entries directory / String.sub (Test_key.hex key) 0 2
let entry directory key = shard directory key / Test_key.hex key
let staging directory = index_path directory / "tmp"

let prepare directory =
  Store.create (store_path directory) ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
  result_ok (open_ (index_path directory))

let with_fixture name check_fixture =
  let directory = Filename.temp_file ~temp_dir:(Sys.getcwd ()) name ".test" in
  Unix.unlink directory;
  Unix.mkdir directory 0o700;
  match
    let index = prepare directory in
    Store.with_store (store_path directory) (check_fixture directory index)
  with
  | () -> erase directory
  | exception failure ->
    Printf.eprintf "Evidence: %s\n%!" directory;
    raise failure

let streams = ["stderr", ""; "stdout", "ok\n"]
let with_statement =
  ["result", "\000\255payload"; "statement", "test-statement 1\nclass pass\n"] @ streams
let replacement = ["stderr", "log\n"; "stdout", "another run\n"]

let source_files directory source files =
  let where = directory / source in
  Unix.mkdir where 0o700;
  List.map (fun (name, bytes) ->
    let path = where / name in
    write path bytes;
    name, path) files

let references files = List.map (fun (name, bytes) -> name, Store.hash_bytes bytes) files
let lookup_key index store key fixture = lookup index store key ~names:(List.map fst fixture)
let look index store fixture = lookup_key index store key fixture

let check_files expected actual =
  check "wrong file names or order" (List.map fst expected = List.map fst actual);
  List.iter2 (fun (name, reference) (_, got) ->
    if not (Cas_ref.equal reference got) then
      failwith (Printf.sprintf "%s: expected %s, got %s" name (Cas_ref.text reference) (Cas_ref.text got)))
    expected actual

let expect_miss = function
  | Miss -> ()
  | Hit _ -> failwith "expected a miss"

let expect_hit = function
  | Miss -> failwith "expected a hit"
  | Hit files -> files

let check_restore directory store files expected =
  let into = directory / "restored" in
  Unix.mkdir into 0o700;
  result_ok (restore store files ~into);
  check "restored file names differ" (sorted_names into = List.map fst expected);
  List.iter (fun (name, bytes) -> text bytes (read (into / name))) expected;
  erase into

let blob_path directory reference =
  let reference = Cas_ref.text reference in
  let id = String.sub reference (String.rindex reference ',' + 1)
      (String.length reference - String.rindex reference ',' - 1) in
  store_path directory / "objects" / "blob" / String.sub id 3 2 / id

let corrupt directory key message =
  error "pass-index-corrupt" (entry directory key ^ ": " ^ message)

let system_error path errno = error "pass-index" (path ^ ": " ^ Unix.error_message errno)

let provision_and_hit directory index store =
  expect_miss (result_ok (look index store with_statement));
  let paths = source_files directory "first" with_statement in
  let expected = references with_statement in
  List.iter (fun (_, reference) -> check "blob unexpectedly present" (not (Store.contains store reference))) expected;
  let published = result_ok (publish index store key (List.rev paths)) in
  check_files expected published;
  text format (read (index_path directory / "format"));
  check "unexpected index records" (sorted_names (index_path directory) = ["entries"; "format"; "tmp"]);
  check "unexpected shard names" (sorted_names (entries directory) = ["11"]);
  check "unexpected entry names" (sorted_names (shard directory key) = [Test_key.hex key]);
  check "publication left staging" (sorted_names (staging directory) = []);
  List.iter (fun (_, reference) -> check "published blob is missing" (Store.contains store reference)) expected;
  let index = result_ok (open_ (index_path directory)) in
  let hit = expect_hit (result_ok (look index store with_statement)) in
  check_files expected hit;
  check_restore directory store hit with_statement

let second_publication directory index store =
  let first = source_files directory "first" streams in
  let second = source_files directory "second" replacement in
  check_files (references streams) (result_ok (publish index store key first));
  let old_entry = read (entry directory key) in
  check_files (references replacement) (result_ok (publish index store key second));
  check "entry bytes did not change" (read (entry directory key) <> old_entry);
  let hit = expect_hit (result_ok (look index store replacement)) in
  check_files (references replacement) hit;
  check_restore directory store hit replacement;
  check "replacement left staging" (sorted_names (staging directory) = []);
  List.iter (fun (_, reference) -> check "old blob was collected" (Store.contains store reference)) (references streams)

let evict directory index store =
  let paths = source_files directory "first" streams in
  let published = result_ok (publish index store key paths) in
  let path = entry directory key in
  let bytes = read path in
  Unix.unlink path;
  expect_miss (result_ok (look index store streams));
  write (staging directory / Test_key.hex key) bytes;
  expect_miss (result_ok (look index store streams));
  text bytes (read (staging directory / Test_key.hex key));
  ignore (result_ok (publish index store key paths));
  ignore (expect_hit (result_ok (look index store streams)));
  erase (index_path directory);
  let reopened = result_ok (open_ (index_path directory)) in
  expect_miss (result_ok (look reopened store streams));
  List.iter (fun (_, reference) -> check "eviction removed a blob" (Store.contains store reference)) published;
  check_files published (result_ok (publish reopened store key paths))

let missing_blob directory index store =
  let paths = source_files directory "first" streams in
  let published = result_ok (publish index store key paths) in
  let path = entry directory key in
  let before = read path in
  let missing = List.assoc "stdout" published in
  Unix.unlink (blob_path directory missing);
  check "fixture blob still present" (not (Store.contains store missing));
  expect_miss (result_ok (look index store streams));
  text before (read path);
  let next = source_files directory "second" replacement in
  ignore (result_ok (publish index store key next));
  check_files (references replacement) (expect_hit (result_ok (look index store replacement)))

let corrupt_blob directory index store =
  let paths = source_files directory "first" streams in
  let published = result_ok (publish index store key paths) in
  let reference = List.assoc "stdout" published in
  let object_path = blob_path directory reference in
  let bytes = read object_path in
  Unix.chmod object_path 0o600;
  write object_path (String.sub bytes 0 (String.length bytes - 1) ^ "!");
  let hit = expect_hit (result_ok (look index store streams)) in
  let into = directory / "restore-corrupt" in
  Unix.mkdir into 0o700;
  (* The store ABI specifies only the end of the diagnostic. *)
  (match restore store hit ~into with
   | Error (code, message) ->
     text "store-corrupt" code;
     check ("missing corrupt reference in diagnostic: " ^ message)
       (String.ends_with ~suffix:("corrupt " ^ Cas_ref.text reference) message)
   | Ok () -> failwith "restored a corrupt blob");
  check "corrupt bytes appeared at their final path" (absent (into / "stdout"))

let wrong_entry directory index store =
  let paths = source_files directory "first" streams in
  let files = result_ok (publish index store key paths) in
  let path = entry directory key in
  let bytes = read path in
  let other = entry directory other_key in
  write other bytes;
  corrupt directory other_key "key differs from the file name"
    (lookup_key index store other_key streams);
  (* Name validation must precede checking whether any blob is present. *)
  Unix.unlink (blob_path directory (List.assoc "stdout" files));
  corrupt directory key "files differ from those of the run"
    (look index store with_statement);
  corrupt directory key "files differ from those of the run"
    (lookup index store key ~names:["stderr"; "wrong"]);
  text bytes (read path)

let special_entry directory index store =
  let paths = source_files directory "first" streams in
  ignore (result_ok (publish index store key paths));
  let path = entry directory key and saved = directory / "real-entry" in
  Unix.rename path saved;
  Unix.mkdir path 0o700;
  corrupt directory key "not a regular file" (look index store streams);
  Unix.rmdir path;
  Unix.symlink saved path;
  corrupt directory key "not a regular file" (look index store streams);
  Unix.unlink path;
  Unix.symlink (directory / "absent") path;
  corrupt directory key "not a regular file" (look index store streams);
  Unix.unlink path;
  Unix.mkfifo path 0o600;
  let ready, result = Unix.pipe ~cloexec:true () in
  match Unix.fork () with
  | 0 ->
    Unix.close ready;
    let status =
      try
        Store.with_store (store_path directory) (fun store ->
          corrupt directory key "not a regular file" (look index store streams));
        send result;
        0
      with failure -> Printf.eprintf "%s\n%!" (Printexc.to_string failure); 1
    in
    Unix._exit status
  | pid ->
    Unix.close result;
    Fun.protect ~finally:(fun () -> Unix.close ready; stop pid) (fun () -> receive ready; reap pid)

let invalid_indexes directory index store =
  let root = index_path directory and wrong = directory / "wrong-index" in
  Unix.mkdir wrong 0o700;
  error "pass-index" (wrong ^ ": not an index of passes") (open_ wrong);
  write (wrong / "format") "build-engine-action-index 1\n";
  error "pass-index" (wrong ^ ": not an index of passes") (open_ wrong);
  text "build-engine-action-index 1\n" (read (wrong / "format"));
  write (wrong / "format") (format ^ "\000");
  error "pass-index" (wrong ^ ": not an index of passes") (open_ wrong);
  let paths = source_files directory "first" streams in
  let temporary = staging directory in
  Unix.rmdir temporary;
  write temporary "not a directory";
  (match publish index store key paths with
   | Error ("pass-index", _) -> ()
   | Error (code, message) -> failwith (code ^ ": " ^ message)
   | Ok _ -> failwith "published through a non-directory tmp");
  expect_miss (result_ok (look index store streams));
  text "not a directory" (read temporary);
  Unix.unlink temporary;
  Unix.mkdir temporary 0o700;
  Unix.mkdir (shard directory key) 0o700;
  Unix.rmdir (shard directory key);
  write (shard directory key) "not a shard";
  system_error (entry directory key) Unix.ENOTDIR (look index store streams);
  text "not a shard" (read (shard directory key));
  erase (entries directory);
  write (entries directory) "not an entries directory";
  system_error (entry directory key) Unix.ENOTDIR (look index store streams);
  text format (read (root / "format"))

let duplicate_streams directory index store =
  let paths = source_files directory "first" streams in
  List.iter (fun name ->
    invalid_argument (fun () -> publish index store key ((name, List.assoc name paths) :: paths));
    expect_miss (result_ok (look index store streams));
    check "duplicate name left staging" (sorted_names (staging directory) = []))
    ["stderr"; "stdout"]

let concurrent directory index store =
  let paths = source_files directory "first" streams in
  let next = source_files directory "second" replacement in
  let first = references streams and second = references replacement in
  check_files first (result_ok (publish index store key paths));
  let ready, done_ = Unix.pipe ~cloexec:true () in
  let start, release = Unix.pipe ~cloexec:true () in
  match Unix.fork () with
  | 0 ->
    Unix.close ready;
    Unix.close release;
    let status =
      try
        let index = result_ok (open_ (index_path directory)) in
        Store.with_store (store_path directory) (fun store ->
          receive start;
          for _ = 1 to 16 do
            check_files second (result_ok (publish index store key next));
            check_files first (result_ok (publish index store key paths))
          done;
          check_files second (result_ok (publish index store key next)));
        send done_;
        0
      with failure -> Printf.eprintf "%s\n%!" (Printexc.to_string failure); 1
    in
    Unix._exit status
  | pid ->
    Unix.close done_;
    Unix.close start;
    Fun.protect ~finally:(fun () -> Unix.close ready; Unix.close release; stop pid) (fun () ->
      check_files first (expect_hit (result_ok (look index store streams)));
      send release;
      (* Give the child generous time on a loaded machine; use a pipe, not an elapsed time
         estimate, to decide when the last publication must have finished. *)
      let until = Test_linux.monotonic_time () +. 20. in
      let rec observe () =
        let files = expect_hit (result_ok (look index store streams)) in
        if files <> first then check_files second files;
        match Unix.select [ready] [] [] 0. with
        | [], _, _ ->
          check "concurrent publisher did not finish" (Test_linux.monotonic_time () < until);
          observe ()
        | _ -> receive ready
      in
      observe ();
      reap pid;
      check_files second (expect_hit (result_ok (look index store streams))))

let accepted_fields = function
  | [bytes; hex; count] -> unhex bytes, hex, int_of_string count
  | _ -> failwith "expected entry bytes, key and file count"

let suite () =
  check_vectors "pass-entry.tsv" accepted_fields (fun _ (bytes, hex, count) ->
    let key, files = ok (decode bytes) in
    text hex (Test_key.hex key);
    check "wrong file count" (List.length files = count);
    text bytes (encode key files));
  check_vectors "pass-entry-refused.tsv" refused_fields (fun name (bytes, expected) ->
    refuses expected (decode bytes);
    with_fixture name (fun directory index store ->
      Unix.mkdir (shard directory key) 0o700;
      write (entry directory key) bytes;
      corrupt directory key expected (look index store streams)));
  test "encode refuses unordered or duplicate names" (fun () ->
    let files = references streams in
    invalid_argument (fun () -> encode key (List.rev files));
    invalid_argument (fun () -> encode key (List.hd files :: files)));
  List.iter (fun (name, run) -> test name (fun () -> with_fixture name run))
    [
      "publish-and-reopen", provision_and_hit;
      "second-publication-replaces", second_publication;
      "entry-and-whole-index-eviction", evict;
      "missing-blob-is-a-miss", missing_blob;
      "corrupt-blob-refuses-restore", corrupt_blob;
      "wrong-entry-key-or-names", wrong_entry;
      "non-regular-entries", special_entry;
      "invalid-index-directory-states", invalid_indexes;
      "duplicate-stream-names-are-refused", duplicate_streams;
      "lookup-across-concurrent-publications", concurrent;
    ];
  finish ()

(* A separate process opens the same real index and store after each interrupted publication.
   The markers bound the publication in strace, excluding tool loading and fixture setup. *)
let drive operation directory =
  if operation = "prepare" then (
    ignore (prepare directory);
    ignore (source_files directory "source" with_statement)
  ) else
    let index = result_ok (open_ (index_path directory)) in
    Store.with_store (store_path directory) (fun store ->
      match operation with
      | "publish" ->
        let expected = references with_statement in
        let paths = List.map (fun (name, _) -> name, directory / "source" / name) with_statement in
        Printf.printf "begin publication\n%!";
        let result = publish index store key paths in
        Printf.printf "end publication\n%!";
        check_files expected (result_ok result)
      | "lookup" ->
        (match result_ok (look index store with_statement) with
         | Miss -> print_endline "miss"
         | Hit files ->
           check_files (references with_statement) files;
           check_restore directory store files with_statement;
           print_endline "hit")
      | _ -> failwith ("unknown drive operation " ^ operation))

let () =
  match Array.to_list Sys.argv with
  | [_] -> suite ()
  | [_; "drive"; operation; directory] ->
    (try drive operation directory with failure ->
      Printf.eprintf "FAIL %s: %s\n%!" directory (Printexc.to_string failure);
      exit 1)
  | _ -> Printf.eprintf "usage: passes_test [drive prepare|publish|lookup DIRECTORY]\n"; exit 2
