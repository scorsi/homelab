(* The tests of the OCaml binding of the store's C ABI: its results, its errors and the release
   of what the store allocates, on success and on error. ownership.c wraps the ABI in this
   executable only, to count those objects and to inject faults. *)

external ownership : bool -> unit = "dn_test_ownership"
external ownership_delta_raw : bool -> int -> int -> int -> unit = "dn_test_ownership_delta"
external fail_next_blake3 : unit -> unit = "dn_test_fail_next_blake3"
external incompatible_abi : bool -> unit = "dn_test_incompatible_abi"
external reject_cas_reference : unit -> unit = "dn_test_reject_cas_reference"
external malform_cas_result : unit -> unit = "dn_test_malform_cas_result"
external fail_buffer_copy : int -> unit = "dn_test_fail_buffer_copy"

let ownership_delta ?(trees = 0) store_open errors buffers =
  ownership_delta_raw store_open errors buffers trees

let report line = Printf.printf "%s\n%!" line
let ( / ) = Filename.concat
let read file = In_channel.with_open_bin file In_channel.input_all
let new_file name bytes =
  Out_channel.with_open_gen [Open_wronly; Open_creat; Open_excl; Open_binary] 0o600 name
    (fun channel -> Out_channel.output_string channel bytes)
let stat_opt name =
  try Some (Unix.lstat name) with Unix.Unix_error (Unix.ENOENT, _, _) -> None
let unhex text =
  let digit = function
    | '0' .. '9' as c -> Char.code c - 48
    | 'a' .. 'f' as c -> Char.code c - 87
    | _ -> raise Exit
  in
  if String.length text mod 2 <> 0 then raise Exit;
  String.init (String.length text lsr 1) (fun i ->
      Char.chr ((digit text.[2*i] lsl 4) lor digit text.[2*i+1]))

let expect_store_error fn =
  match fn () with
  | exception Store.Error (_, msg) -> assert (msg <> "")
  | _ -> failwith "expected a store error"

let expect_hash_error store_open fn =
  fail_next_blake3 ();
  (match fn () with
   | exception Store.Error (1, "hash file: invalid argument") -> ()
   | _ -> failwith "expected the injected hash error");
  ownership store_open

let cas_ref () =
  let digest = "0123456789abcdef" in
  let digest = digest ^ digest ^ digest ^ digest in
  let text = "blob,18446744073709551615,b3:" ^ digest in
  let wire = "\001" ^ String.make 8 '\xff' ^ "\001" ^ unhex digest in
  let reference = Option.get (Cas_ref.of_text text) in
  let decoded = Option.get (Cas_ref.blob_of_wire wire) in
  assert (Cas_ref.equal reference decoded && Cas_ref.compare reference decoded = 0);
  assert (Cas_ref.wire reference = wire && Cas_ref.text decoded = text);
  let zero = Option.get (Cas_ref.of_text ("blob,000,b3:" ^ digest)) in
  assert (Cas_ref.text zero = "blob,0,b3:" ^ digest);
  assert (Cas_ref.compare zero reference < 0 && not (Cas_ref.equal zero reference));
  List.iter (fun s -> assert (Cas_ref.of_text s = None))
    ["tree,0,b3:" ^ digest; "blob,0,sha256:" ^ digest;
     "blob,0,b3:" ^ String.sub digest 1 63; "blob,0,b3:" ^ digest ^ "0";
     "blob,0,b3:g" ^ String.sub digest 1 63;
     "blob,0,b3:" ^ String.uppercase_ascii digest;
     "blob,0x1,b3:" ^ digest; "blob,-1,b3:" ^ digest;
     "blob,18446744073709551616,b3:" ^ digest];
  List.iter (fun s -> assert (Cas_ref.blob_of_wire s = None))
    [String.sub wire 0 41; wire ^ "\000"; "\002" ^ String.sub wire 1 41;
     String.sub wire 0 9 ^ "\002" ^ String.sub wire 10 32];
  report "PASS blob reference wire/text round trip and validation"

let any_references vectors =
  let open Cas_ref in
  List.iter (fun (reference, tag, kind, size, digest) ->
      let raw = String.make 1 tag ^ "\000\000\000\000\000\000\000\000\001" ^ unhex digest in
      let wire = Bytes.of_string raw in
      Bytes.set_int64_le wire 1 size;
      let wire = Bytes.to_string wire in
      let text = Printf.sprintf "%s,%Lu,b3:%s" kind size digest in
      assert (any_wire reference = wire);
      assert (any_text reference = text);
      let of_wire = Option.get (any_of_wire wire) in
      let of_text = Option.get (any_of_text text) in
      assert (any_equal reference of_wire);
      assert (any_equal of_wire of_text);
      assert (any_compare reference of_text = 0);
      assert (any_of_wire (String.sub wire 0 41) = None);
      assert (any_of_wire (wire ^ "\000") = None);
      assert (any_of_wire ("\000" ^ String.sub wire 1 41) = None);
      assert (any_of_wire (String.sub wire 0 9 ^ "\002" ^ unhex digest) = None);
      let with_size s = kind ^ "," ^ s ^ ",b3:" ^ digest in
      assert (any_text (Option.get (any_of_text (with_size ("00" ^ Int64.to_string size)))) = text);
      List.iter (fun s -> assert (any_of_text s = None))
        [with_size ""; with_size "-1"; with_size "0x1"; with_size "18446744073709551616";
         "unknown,0,b3:" ^ digest; kind ^ ",0,sha256:" ^ digest;
         kind ^ ",0,b3:" ^ String.uppercase_ascii digest;
         kind ^ ",0,b3:" ^ String.sub digest 0 63; kind ^ ",0,b3:g" ^ String.sub digest 1 63];
      (match reference with
       | Blob blob ->
           assert (any_wire reference = Cas_ref.wire blob);
           assert (any_text reference = Cas_ref.text blob);
           let larger = Option.get (Cas_ref.of_text (with_size "18446744073709551615")) in
           assert (any_compare reference (Blob larger) = Cas_ref.compare blob larger)
       | Tree _ | Node _ ->
           assert (blob_of_wire wire = None);
           assert (Cas_ref.of_text text = None)))
    vectors;
  List.iter (fun (left, _, _, _, _) ->
      List.iter (fun (right, _, _, _, _) ->
          assert (any_compare left right = String.compare (any_wire left) (any_wire right));
          assert (any_equal left right = (any_wire left = any_wire right)))
        vectors)
    vectors

let tree_boundary work =
  let open Cas_ref in
  let directory = work / "abi4-store" in
  Store.create directory ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
  ownership_delta false 0 0;
  let zero_digest = "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213" in
  let link_digest = "190099952ece0b6bad1253b39d413ec950901b2386ce9bf7ee04b74e62736862" in
  let node_digest = "c8f30573b34c4852fc7c7aa1f137eadf0c2863f2670036ced51098d85ef6ec8d" in
  let zero = "blob,1,b3:" ^ zero_digest in
  let link = "tree,19,b3:" ^ link_digest in
  let one = "node,58,b3:" ^ node_digest in
  let blob = Option.get (of_text zero) in
  let tree = match any_of_text link with Some (Tree tree) -> tree | _ -> assert false in
  let node = match any_of_text one with Some (Node node) -> node | _ -> assert false in
  any_references
    [Blob blob, '\001', "blob", 1L, zero_digest; Tree tree, '\002', "tree", 19L, link_digest;
     Node node, '\003', "node", 58L, node_digest];
  assert ([Store.err_invalid; Store.err_io; Store.err_corrupt; Store.err_exists;
           Store.err_memory; Store.err_missing] = [1; 2; 3; 4; 5; 6]);
  let object_path kind digest =
    directory / "objects" / kind / String.sub digest 0 2 / ("b3:" ^ digest) in
  let corrupt path =
    let bytes = Bytes.of_string (read path) in
    Bytes.set bytes 5 '!';
    Out_channel.with_open_bin path (fun channel -> Out_channel.output_bytes channel bytes) in
  let ok ?(trees = 0) buffers action =
    let result = action () in
    ownership_delta ~trees true 0 buffers;
    result in
  let error ?(errors = 1) ?(buffers = 0) ?suffix label code action =
    match action () with
    | exception Store.Error (actual, message) ->
        if actual <> code || message = "" ||
           not (Option.fold ~none:true ~some:(fun suffix -> String.ends_with ~suffix message) suffix) then
          failwith (Printf.sprintf "%s: unexpected Store.Error (%d, %S); expected code %d%s"
                      label actual message code
                      (Option.fold ~none:"" ~some:(Printf.sprintf " with suffix %S") suffix));
        ownership_delta true errors buffers
    | _ -> failwith (label ^ ": expected Store.Error") in
  let missing label reference action = error ~suffix:("missing " ^ reference) label Store.err_missing action in
  let corrupt_error label reference action = error ~suffix:("corrupt " ^ reference) label Store.err_corrupt action in
  let invalid label action = error label Store.err_invalid action in
  Store.with_store directory (fun store ->
      let put_tree entries () = Store.put_tree store entries in
      let put_node refs payload () = Store.put_node store ~refs ~payload in
      let read_node node () = Store.read_node store node in
      let read_tree tree () = Store.read_tree store tree in
      let closure reference () = Store.closure store reference in
      let materialize tree dest () = Store.materialize_tree store tree dest ~writable:true in
      let target path = work / ("abi4-" ^ path) in
      let absent path = assert (stat_opt path = None) in
      let dest = target "missing-root" in
      missing "materialize absent root" (link ^ {| at "."|}) (materialize tree dest);
      absent dest;
      missing "put_tree with absent blob" zero (put_tree ["missing", Store.File blob]);
      missing "put_node with absent blob" zero (put_node [Blob blob] "");
      missing "read absent node" one (read_node node);
      missing "closure of absent node" one (closure (Node node));
      missing "closure of absent tree" link (closure (Tree tree));
      missing "read absent tree" link (read_tree tree);
      let dest = target "missing-blob" in
      missing "materialize absent blob" zero (fun () -> Store.materialize store blob dest false);
      absent dest;
      assert (List.equal any_equal (ok 1 (closure (Blob blob))) [Blob blob]);

      let source = target "zero" in
      new_file source "\000";
      assert (Cas_ref.equal (Store.put_file store source) blob);
      invalid "put_tree with invalid name" (put_tree ["bad/name", Store.File blob]);
      invalid "put_node with oversized payload" (put_node [] (String.make 65537 '\000'));
      invalid "materialize_tree with relative destination" (materialize tree "relative");
      reject_cas_reference ();
      invalid "read_node with rejected ABI reference" (read_node node);
      reject_cas_reference ();
      invalid "closure with rejected ABI reference" (closure (Tree tree));
      reject_cas_reference ();
      invalid "read_tree with rejected ABI reference" (read_tree tree);

      let link_tree = ok 0 (put_tree ["\xffx", Store.Symlink "../"]) in
      assert (any_equal (Tree link_tree) (Tree tree));
      assert (ok ~trees:1 0 (read_tree link_tree) = ["\xffx", Store.Symlink "../"]);
      let single_node = ok 0 (put_node [Blob blob] "\xff\000") in
      assert (any_equal (Node single_node) (Node node));
      let refs, payload = ok 2 (read_node single_node) in
      assert (List.equal any_equal refs [Blob blob]);
      assert (payload = "\xff\000");
      let empty = ok 0 (put_node [] "") in
      assert (ok 2 (read_node empty) = ([], ""));
      let name = "a\"b\\\n\xff" in
      let sub = ok 0 (put_tree [name, Store.Executable blob]) in
      let mixed = ok 0 (put_tree ["\xffx", Store.Symlink "../"; "\x80", Store.Executable blob;
                                   "child", Store.Directory sub; "a", Store.File blob]) in
      let entries = ok ~trees:1 0 (read_tree mixed) in
      (match entries with
       | ["a", Store.File file; "child", Store.Directory child;
          "\x80", Store.Executable executable; "\xffx", Store.Symlink "../"] ->
           assert (equal file blob && equal executable blob && any_equal (Tree child) (Tree sub))
       | _ -> failwith "read_tree did not return the four entries in canonical order");
      assert (any_equal (Tree (ok 0 (put_tree entries))) (Tree mixed));
      let root = ok 0 (put_tree ["link", Store.Symlink "no-target"; "lib", Store.Directory sub;
                                 "regular", Store.File blob]) in
      let refs = [Tree root; Blob blob; Node node; Blob blob] in
      let parent = ok 0 (put_node refs "\xff\000opaque") in
      let read_refs, payload = ok 2 (read_node parent) in
      assert (List.equal any_equal read_refs refs);
      assert (payload = "\xff\000opaque");
      assert (List.equal any_equal (ok 1 (closure (Node parent))) [Node parent; Tree root; Blob blob; Node node; Tree sub]);

      List.iter (fun (writable, mode, execute) ->
          let dest = target (if writable then "writable" else "read-only") in
          let directory = dest / "lib" in
          let regular = dest / "regular" and executable = directory / name in
          (* Restore write permission for the runner's cleanup, even if a mode
             assertion below detects a mismatch. *)
          let restore path =
            match stat_opt path with
            | Some stat when stat.Unix.st_kind = Unix.S_REG || stat.st_kind = Unix.S_DIR ->
                Unix.chmod path (stat.st_perm lor 0o200)
            | _ -> () in
          let root_stat, dir_stat, regular_stat, exec_stat =
            Fun.protect ~finally:(fun () -> List.iter restore [dest; directory; regular; executable])
              (fun () ->
                 Store.materialize_tree store root dest ~writable;
                 Unix.lstat dest, Unix.lstat directory, Unix.lstat regular, Unix.lstat executable) in
          ownership_delta true 0 0;
          assert (root_stat.st_kind = Unix.S_DIR && root_stat.st_perm = execute);
          assert (dir_stat.st_kind = Unix.S_DIR && dir_stat.st_perm = execute);
          assert (regular_stat.st_kind = Unix.S_REG && regular_stat.st_perm = mode);
          assert (exec_stat.st_kind = Unix.S_REG && exec_stat.st_perm = execute);
          assert (read regular = "\000");
          assert (read executable = "\000");
          let link = dest / "link" in
          assert ((Unix.lstat link).st_kind = Unix.S_LNK);
          assert (Unix.readlink link = "no-target");
          error "materialize_tree at existing destination" Store.err_exists (materialize root dest))
        [false, 0o444, 0o555; true, 0o644, 0o755];

      (* Safe OCaml callers cannot build malformed references. After a successful
         ABI call the wrapper can still substitute a malformed wire value while
         tracking the real allocations, so result decoding must release them. *)
      malform_cas_result ();
      error ~errors:0 ~buffers:2 "read_node decoding malformed result" Store.err_invalid (read_node single_node);
      malform_cas_result ();
      error ~errors:0 ~buffers:1 "closure decoding malformed result" Store.err_invalid (closure (Node parent));
      malform_cas_result ();
      (match read_tree link_tree () with
       | exception Store.Error (code, "invalid tree entry returned by store") ->
           assert (code = Store.err_invalid);
           ownership_delta ~trees:1 true 0 0
       | _ -> failwith "read_tree did not report the malformed entry as invalid");

      let copy_failure ?(trees = 0) label ordinal buffers call =
        fail_buffer_copy ordinal;
        match call () with
        | exception Out_of_memory -> ownership_delta ~trees true 0 buffers
        | _ -> failwith (label ^ ": expected Out_of_memory while copying a store result") in
      copy_failure "read_node copy 1" 1 2 (read_node single_node);
      copy_failure "read_node copy 2" 2 2 (read_node single_node);
      copy_failure "closure copy" 1 1 (closure (Node parent));
      copy_failure ~trees:1 "read_tree copy 1" 1 0 (read_tree link_tree);
      copy_failure ~trees:1 "read_tree copy 2" 2 0 (read_tree link_tree);

      let blob_path = object_path "blob" zero_digest in
      let nested = zero ^ {| at "lib/a\"b\\\x0a\xff"|} in
      Unix.unlink blob_path;
      let dest = target "missing-child" in
      missing "materialize missing child" nested (materialize root dest);
      Unix.chmod dest 0o700;
      Unix.chmod (dest / "lib") 0o700;
      absent (dest / "lib" / name);
      let refs, payload = ok 2 (read_node single_node) in
      assert (List.equal any_equal refs [Blob blob] && payload = "\xff\000");
      assert (Cas_ref.equal (Store.put_file store source) blob);
      corrupt blob_path;
      corrupt_error "put_tree with corrupt blob" zero (put_tree ["corrupt", Store.File blob]);
      corrupt_error "put_node with corrupt blob" zero (put_node [Blob blob] "");
      let dest = target "corrupt-child" in
      corrupt_error "materialize corrupt child" nested (materialize root dest);
      Unix.chmod dest 0o700;
      Unix.chmod (dest / "lib") 0o700;
      absent (dest / "lib" / name);

      corrupt (object_path "node" node_digest);
      corrupt_error "read corrupt node" one (read_node single_node);
      corrupt_error "closure reaches corrupt node" one (closure (Node parent));
      corrupt (object_path "tree" link_digest);
      corrupt_error "read corrupt tree" link (read_tree tree);
      let dest = target "corrupt-root" in
      corrupt_error "materialize corrupt root" (link ^ {| at "."|}) (materialize tree dest);
      absent dest;

      let leaf_digest = "4032d48a41254d3a84fcb75bf4d7496dca7bf7fbd605814d1e3fc44cb351184f" in
      let leaf_ref = "tree,10,b3:" ^ leaf_digest in
      let leaf = ok 0 (put_tree []) in
      assert (any_text (Tree leaf) = leaf_ref);
      assert (ok ~trees:1 0 (read_tree leaf) = []);
      let name = String.make 255 '\xff' in
      let root = List.fold_left (fun child name ->
          ok 0 (put_tree [name, Store.Directory child])) leaf (List.init 8 (fun _ -> name)) in
      Unix.unlink (object_path "tree" leaf_digest);
      let segment = String.concat "" (List.init 255 (fun _ -> "\\xff")) in
      let path = String.concat "/" (List.init 8 (fun _ -> segment)) in
      let suffix = "missing " ^ leaf_ref ^ " at \"" ^ path ^ "\"" in
      assert (String.length suffix > 8192);
      (match materialize root (target "long-missing-tree") () with
       | exception Store.Error (code, message) ->
           ownership_delta true 1 0;
           assert (code = Store.err_missing);
           if not (String.ends_with ~suffix message) then
             failwith (Printf.sprintf "long missing-tree diagnostic (%d bytes) lacks the complete escaped path"
                         (String.length message))
       | () -> failwith "expected missing tree at the end of the long path"));
  ownership false;
  report "PASS store ABI 5 round trips, diagnostics and ownership on success and error paths"

let creation work =
  let good = work / "good" in
  new_file good "bytes to hash\n";
  expect_store_error (fun () -> Store.with_store (work / "missing") (fun _ -> ()));
  ownership false;
  let created = work / "created-store" in
  let create layout_version = Store.create created ~layout_version ~algorithm:"b3" ~encoding:"none" in
  let expect_abi_mismatch operation =
    match operation () with
    | exception Store.Error (code, "store ABI version mismatch: expected 5, got 0") ->
        assert (code = Store.err_invalid)
    | _ -> failwith "expected the incompatible store ABI to be refused"
  in
  incompatible_abi true;
  expect_abi_mismatch (fun () -> Store.blake3 "test");
  expect_abi_mismatch (fun () -> Store.hash_file good);
  expect_abi_mismatch (fun () -> create 1l);
  expect_abi_mismatch (fun () -> Store.with_store created (fun _ -> ()));
  incompatible_abi false;
  assert (not (Sys.file_exists created));
  report "PASS incompatible store ABI refuses operations";
  expect_store_error (fun () -> create 2l);
  ownership false;
  create 1l;
  ownership false;
  expect_store_error (fun () -> create 1l);
  ownership false;
  Store.with_store created (fun _ -> ownership true);
  ownership false;
  report "PASS explicit store creation and create error ownership";
  expect_hash_error false (fun () -> Store.blake3 "test")

let () =
  let work = Sys.getcwd () / "binding-work" in
  Unix.mkdir work 0o700;
  (* First, because it expects that the store has allocated nothing yet. *)
  tree_boundary work;
  cas_ref ();
  creation work
