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
  let cwd = Sys.getcwd () in
  let directory = Filename.temp_file ~temp_dir:cwd name ".test" in
  Unix.unlink directory;
  Unix.mkdir directory 0o700;
  match
    let index = prepare directory in
    Fun.protect ~finally:(fun () -> Unix.chdir cwd) (fun () ->
      Store.with_store (store_path directory) (check_fixture directory index))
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

let damage_blob directory reference =
  let object_path = blob_path directory reference in
  let bytes = read object_path in
  Unix.chmod object_path 0o600;
  write object_path (String.sub bytes 0 (String.length bytes - 1) ^ "!")

let store_corrupt reference (code, message) =
  (* The store ABI specifies only the end of the diagnostic. *)
  text "store-corrupt" code;
  check ("missing corrupt reference in diagnostic: " ^ message)
    (String.ends_with ~suffix:("corrupt " ^ Cas_ref.text reference) message)

let corrupt_blob directory index store =
  let paths = source_files directory "first" streams in
  let published = result_ok (publish index store key paths) in
  let reference = List.assoc "stdout" published in
  damage_blob directory reference;
  match look index store streams with
  | Error diagnostic -> store_corrupt reference diagnostic
  | Ok Miss -> failwith "a corrupt blob became a miss"
  | Ok (Hit files) ->
    check_files published files;
    let into = directory / "restore-corrupt" in
    Unix.mkdir into 0o700;
    (match restore store files ~into with
     | Error diagnostic -> store_corrupt reference diagnostic
     | Ok () -> failwith "restored a corrupt blob");
    check "restore did not leave the preceding file" (sorted_names into = ["stderr"]);
    text "" (read (into / "stderr"))

let store_error_before_miss directory index store =
  let paths = source_files directory "first" streams in
  let published = result_ok (publish index store key paths) in
  let missing = List.assoc "stderr" published and broken = List.assoc "stdout" published in
  Unix.unlink (blob_path directory missing);
  check "fixture blob still present" (not (Store.contains store missing));
  damage_blob directory broken;
  match look index store streams with
  | Error diagnostic -> store_corrupt broken diagnostic
  | Ok _ -> failwith "lookup stopped at the missing blob before asking for the corrupt one"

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

let without_blocking run =
  let ready, result = Unix.pipe ~cloexec:true () in
  match Unix.fork () with
  | 0 ->
    Unix.close ready;
    let status =
      try
        run ();
        send result;
        0
      with failure -> Printf.eprintf "%s\n%!" (Printexc.to_string failure); 1
    in
    Unix._exit status
  | pid ->
    Unix.close result;
    Fun.protect ~finally:(fun () -> Unix.close ready; stop pid) (fun () -> receive ready; reap pid)

let special_entry directory _ _ shape =
  let paths = source_files directory "first" streams in
  let index = result_ok (open_ (index_path directory)) in
  let path = entry directory key and saved = directory / "real-entry" in
  Store.with_store (store_path directory) (fun store ->
    ignore (result_ok (publish index store key paths)));
  Unix.rename path saved;
  (match shape with
   | `Directory -> Unix.mkdir path 0o700
   | `Symlink -> Unix.symlink saved path
   | `Dangling -> Unix.symlink (directory / "absent") path
   | `Pipe -> Unix.mkfifo path 0o600
   | `Socket ->
     (* A relative address keeps the Unix socket name below the kernel's limit. *)
     let socket = Unix.socket ~cloexec:true Unix.PF_UNIX Unix.SOCK_STREAM 0 in
     let cwd = Sys.getcwd () in
     Fun.protect ~finally:(fun () -> Unix.chdir cwd; Unix.close socket) (fun () ->
       Unix.chdir (shard directory key);
       Unix.bind socket (Unix.ADDR_UNIX (Test_key.hex key))));
  without_blocking (fun () ->
    Store.with_store (store_path directory) (fun store ->
      corrupt directory key "not a regular file" (look index store streams)))

let wrong_index directory where setup =
  let path = directory / where in
  setup path;
  without_blocking (fun () ->
    error "pass-index" (path ^ ": not an index of passes") (open_ path))

let inaccessible path check_access =
  Unix.chmod path 0;
  Fun.protect ~finally:(fun () -> Unix.chmod path 0o700) check_access

let bad_component directory index store component make_bad =
  let files = source_files directory "first" streams in
  ignore (result_ok (publish index store key files));
  let path = component directory in
  let original = directory / "moved-directory" in
  Unix.rename path original;
  make_bad original path;
  (* O4 notices EEXIST; the lookup diagnoses the first component that is not a directory. *)
  let index = result_ok (open_ (index_path directory)) in
  error "pass-index-corrupt" (path ^ ": not a directory") (look index store streams)

let bad_tmp directory _ store =
  let paths = source_files directory "first" streams in
  let temporary = staging directory in
  Unix.rmdir temporary;
  write temporary "not a directory";
  let index = result_ok (open_ (index_path directory)) in
  system_error temporary Unix.ENOTDIR (publish index store key paths);
  expect_miss (result_ok (look index store streams));
  text "not a directory" (read temporary)

let publication_link directory index store component ~dangling =
  let paths = source_files directory "first" streams in
  let link = component directory in
  let target = directory / "outside" in
  let marker = target / "keep" in
  let tmp = staging directory in
  (* For the shard the name is absent; the other two start as empty directories. *)
  if not (absent link) then Unix.rmdir link;
  if not dangling then (
    Unix.mkdir target 0o700;
    write marker "outside the pass index\n");
  Unix.symlink target link;
  system_error link Unix.ELOOP (publish index store key paths);
  text target (Unix.readlink link);
  if dangling then check "publication created the dangling link's destination" (absent target)
  else (
    check "publication added something outside the index" (sorted_names target = ["keep"]);
    text "outside the pass index\n" (read marker));
  if link <> tmp then check "publication left staging" (sorted_names tmp = []);
  Unix.unlink link;
  ignore (result_ok (open_ (index_path directory)));
  expect_miss (result_ok (look index store streams))

let recover_components directory index store =
  let paths = source_files directory "first" streams in
  ignore (result_ok (publish index store key paths));
  erase (entries directory);
  erase (staging directory);
  expect_miss (result_ok (look index store streams));
  let reopened = result_ok (open_ (index_path directory)) in
  List.iter (fun path ->
    check "recreated directory is not empty" (sorted_names path = []);
    check "recreated directory mode is not 0700" ((Unix.stat path).Unix.st_perm = 0o700))
    [entries directory; staging directory];
  ignore (result_ok (publish reopened store key paths));
  check_files (references streams) (expect_hit (result_ok (look reopened store streams)))

let oversized_entry directory index store =
  let paths = source_files directory "first" streams in
  ignore (result_ok (publish index store key paths));
  let path = entry directory key in
  let size = 74 + 46 + String.length "stderr" + 46 + String.length "stdout" in
  check "fixture did not have the canonical length" ((Unix.stat path).Unix.st_size = size);
  List.iter (fun length ->
    Unix.truncate path length;
    corrupt directory key "trailing bytes" (look index store streams))
    [size + 1; size + 2; 64 * 1024 * 1024]

let oversized_entry_of_other_names directory index store =
  let files = ["stderr-for-another-run", ""; "stdout", "ok\n"] in
  let paths = source_files directory "first" files in
  ignore (result_ok (publish index store key paths));
  check_files (references files) (expect_hit (result_ok (look index store files)));
  (* The shorter run's read bound falls within this entry's checksum. *)
  let size = 74 + 46 + String.length "stderr-for-another-run" + 46 + String.length "stdout" in
  check "fixture did not have the canonical length" ((Unix.stat (entry directory key)).Unix.st_size = size);
  corrupt directory key "truncated" (look index store streams)

let oversized_blob () =
  Option.get (Cas_ref.of_text ("blob,4611686018427387904,b3:" ^ String.make 64 'a'))

let oversized_reference directory index store =
  let source = directory / "empty" in
  write source "";
  let stderr = Store.put_file store source in
  let stdout = oversized_blob () in
  check "oversized fixture blob unexpectedly exists" (absent (blob_path directory stdout));
  (* Use a complete entry and checksum, independently of the pass-entry encoder. *)
  let body = "HTST\002\001" ^ String.make 32 '\x11' ^ "\002\000\000\000" ^
    "\006\000\000\000stderr" ^ Cas_ref.wire stderr ^
    "\006\000\000\000stdout" ^ Cas_ref.wire stdout in
  let bytes = body ^ Blake3_digest.wire (Store.blake3 body) in
  Unix.mkdir (shard directory key) 0o700;
  let path = entry directory key in
  write path bytes;
  (match look index store streams with
   | Error (code, message) ->
     text "pass-index-corrupt" code;
     text (path ^ ": not a pass entry") message
   | Ok Miss -> failwith "oversized reference produced a miss instead of pass-index-corrupt"
   | Ok (Hit _) -> failwith "oversized reference produced a hit");
  refuses "not a pass entry" (decode bytes)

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
  test "encode refuses an oversized reference" (fun () ->
    invalid_argument (fun () -> encode key ["stdout", oversized_blob ()]));
  List.iter (fun (name, run) -> test name (fun () -> with_fixture name run))
    [
      "publish-and-reopen", provision_and_hit;
      "second-publication-replaces", second_publication;
      "entry-and-whole-index-eviction", evict;
      "missing-blob-is-a-miss", missing_blob;
      "corrupt-blob-refuses-restore", corrupt_blob;
      "later-store-error-precedes-miss", store_error_before_miss;
      "wrong-entry-key-or-names", wrong_entry;
      "oversized-entry", oversized_entry;
      "oversized-entry-of-other-names", oversized_entry_of_other_names;
      "oversized-reference-is-corruption-not-a-miss", oversized_reference;
      "recreate-missing-entries-and-tmp", recover_components;
      "tmp-is-a-file", bad_tmp;
      "missing-shard-and-root-are-misses", (fun directory index store ->
        expect_miss (result_ok (look index store streams));
        erase (index_path directory);
        expect_miss (result_ok (look index store streams)));
      "lookup-root-is-a-file", (fun directory index store ->
        let root = index_path directory in
        erase root;
        write root "file";
        system_error root Unix.ENOTDIR (look index store streams));
      "lookup-root-permission", (fun directory index store ->
        let root = index_path directory in
        inaccessible root (fun () -> system_error root Unix.EACCES (look index store streams)));
      "opening-a-link-to-an-index", (fun directory index store ->
        let paths = source_files directory "first" streams in
        ignore (result_ok (publish index store key paths));
        let alias = directory / "alias" in
        Unix.symlink (index_path directory) alias;
        let followed = result_ok (open_ alias) in
        check_files (references streams) (expect_hit (result_ok (look followed store streams))));
      "opening-a-format-without-permission", (fun directory _ _ ->
        let root = index_path directory in
        let path = root / "format" in
        inaccessible path (fun () -> system_error path Unix.EACCES (open_ root)));
      "duplicate-stream-names-are-refused", duplicate_streams;
      "lookup-across-concurrent-publications", concurrent;
    ];
  List.iter (fun (name, shape) ->
    test name (fun () -> with_fixture name (fun d i s -> special_entry d i s shape)))
    ["entry-is-a-directory", `Directory; "entry-is-a-symlink", `Symlink;
     "entry-is-a-dangling-symlink", `Dangling; "entry-is-a-pipe", `Pipe; "entry-is-a-socket", `Socket];
  List.iter (fun (name, component) ->
    List.iter (fun (suffix, make_bad) ->
      let name = name ^ suffix in
      test name (fun () -> with_fixture name (fun d i s -> bad_component d i s component make_bad)))
      ["-is-a-file", (fun _ path -> write path "not a directory");
       "-is-a-link", (fun original path -> Unix.symlink original path);
       "-is-a-dangling-link", (fun original path -> Unix.symlink (original / "absent") path)])
    ["entries", entries; "shard", (fun directory -> shard directory key)];
  List.iter (fun (name, component) ->
    List.iter (fun (suffix, dangling) ->
      let name = "publication-refuses-" ^ name ^ "-" ^ suffix in
      test name (fun () -> with_fixture name (fun directory index store ->
        publication_link directory index store component ~dangling)))
      ["directory-link", false; "dangling-link", true])
    ["tmp", staging; "entries", entries; "shard", (fun directory -> shard directory key)];
  List.iter (fun (name, setup) ->
    test name (fun () -> with_fixture name (fun directory _ _ -> wrong_index directory name setup)))
    [
      "opening-an-empty-directory", (fun path -> Unix.mkdir path 0o700);
      "opening-a-file", (fun path -> write path format);
      "opening-a-dangling-link", (fun path -> Unix.symlink (path ^ ".absent") path);
      "opening-the-build-index", (fun path -> Unix.mkdir path 0o700;
        write (path / "format") "build-engine-action-index 1\n");
      "opening-a-format-with-trailing-data", (fun path -> Unix.mkdir path 0o700;
        write (path / "format") (format ^ "\000"));
      "opening-a-format-directory", (fun path -> Unix.mkdir path 0o700; Unix.mkdir (path / "format") 0o700);
      "opening-a-format-link", (fun path -> Unix.mkdir path 0o700;
        write (path / "real") format; Unix.symlink (path / "real") (path / "format"));
      "opening-a-format-pipe", (fun path -> Unix.mkdir path 0o700; Unix.mkfifo (path / "format") 0o600);
    ];
  finish ()

let previous_pass = ("result", "previous\n") :: List.tl with_statement

let traced operation run =
  Printf.printf "begin %s\n%!" operation;
  let result = run () in
  Printf.printf "end %s\n%!" operation;
  match result with
  | Ok value -> value
  | Error (code, message) -> Printf.eprintf "error %s %s\n%!" code message; exit 1

(* A separate invocation opens the same index and store after each interruption.
   The markers exclude process startup, fixture setup, and restoration from the trace. *)
let drive operation directory =
  match operation with
  | "prepare" ->
    Store.create (store_path directory) ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
    ignore (source_files directory "source" with_statement);
    ignore (source_files directory "previous" previous_pass)
  | "open" ->
    ignore (traced "opening" (fun () -> open_ (index_path directory)));
    print_endline "opened"
  | "expand" -> Unix.truncate (entry directory key) (64 * 1024 * 1024)
  | "publish" | "replace-seed" | "lookup" ->
    let index = result_ok (open_ (index_path directory)) in
    Store.with_store (store_path directory) (fun store ->
      match operation with
      | "publish" | "replace-seed" ->
        let folder, files = if operation = "publish" then "source", with_statement else "previous", previous_pass in
        let expected = references files in
        let paths = List.map (fun (name, _) -> name, directory / folder / name) files in
        check_files expected (traced "publication" (fun () -> publish index store key paths))
      | _ ->
        (match traced "lookup" (fun () -> look index store with_statement) with
         | Miss -> print_endline "miss"
         | Hit files ->
           let expected, status =
             if files = references previous_pass then previous_pass, "previous" else with_statement, "hit" in
           check_files (references expected) files;
           check_restore directory store files expected;
           print_endline status))
  | _ -> failwith ("unknown drive operation " ^ operation)

let () =
  match Array.to_list Sys.argv with
  | [_] -> suite ()
  | [_; "drive"; operation; directory] ->
    (try drive operation directory with failure ->
      Printf.eprintf "FAIL %s: %s\n%!" directory (Printexc.to_string failure);
      exit 1)
  | _ ->
    Printf.eprintf "usage: passes_test [drive prepare|open|publish|replace-seed|lookup|expand DIRECTORY]\n";
    exit 2
