open Test_declaration

let passed = ref 0
let failed = ref 0

let test name run =
  match run () with
  | () ->
    incr passed;
    Printf.printf "PASS %s\n%!" name
  | exception failure ->
    incr failed;
    Printf.eprintf "FAIL %s: %s\n%!" name (Printexc.to_string failure)

let check description holds = if not holds then failwith description

let text expected actual =
  if expected <> actual then failwith (Printf.sprintf "expected %S, got %S" expected actual)

let equal_bytes expected actual =
  if expected <> actual then
    failwith (Printf.sprintf "bytes differ (expected %d, got %d)" (String.length expected)
      (String.length actual))

let hex_digit = function
  | '0' .. '9' as digit -> Char.code digit - Char.code '0'
  | 'a' .. 'f' as digit -> Char.code digit - Char.code 'a' + 10
  | digit -> failwith (Printf.sprintf "invalid lowercase hexadecimal digit %C" digit)

let unhex = function
  | "-" -> ""
  | hex ->
    let length = String.length hex in
    check "hex field must be nonempty and have even length" (length > 0 && length mod 2 = 0);
    String.init (length / 2) (fun i ->
      Char.chr ((hex_digit hex.[2 * i] lsl 4) lor hex_digit hex.[2 * i + 1]))

let count text =
  match int_of_string_opt text with
  | Some n when n >= 0 && string_of_int n = text -> n
  | _ -> failwith "expected a canonical nonnegative decimal count"

let valid_name name =
  name <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) name

let read_vectors file convert =
  let contents = In_channel.with_open_bin (Filename.concat "tests/vectors" file) In_channel.input_all in
  check "vector file is empty" (contents <> "");
  let lines =
    match List.rev (String.split_on_char '\n' contents) with
    | "" :: lines -> List.rev lines
    | _ -> failwith "missing final LF"
  in
  let previous = ref "" in
  List.mapi (fun index line ->
    try
      match String.split_on_char '\t' line with
      | name :: fields ->
        check "invalid vector name" (valid_name name);
        check "vector names are not in strictly increasing bytewise order"
          (String.compare !previous name < 0);
        previous := name;
        name, convert fields
      | [] -> failwith "missing vector name"
    with Failure message -> failwith (Printf.sprintf "line %d: %s" (index + 1) message)
  ) lines

let check_vectors file convert check_vector =
  let rows = ref [] in
  test file (fun () -> rows := read_vectors file convert);
  List.iter (fun (name, row) -> test name (fun () -> check_vector name row)) !rows

let declaration_fields = function
  | [bytes] when bytes <> "-" -> unhex bytes
  | _ -> failwith "expected one nonempty byte field"

let paths_fields = function
  | [bytes; number] when bytes <> "-" -> unhex bytes, count number
  | _ -> failwith "expected a nonempty byte field and a count"

let refused_fields = function
  | [bytes; message] ->
    check "message must be nonempty printable ASCII"
      (message <> "" && String.for_all (fun byte -> byte >= ' ' && byte <= '~') message);
    unhex bytes, message
  | _ -> failwith "expected a byte field and a message"

let base = {
  backend = "a"; environments = []; grace_ms = 1;
  limits = { depth = 1; memory_bytes = 1; processor_ms = 1 };
  namespace = "a.b"; scenario = "a:b"; soft_deadline_ms = 1; test = "t";
}

let escaped_text = "\"\\\n\t\r" ^
  (List.init 32 Fun.id |> List.filter (fun code -> not (List.mem code [9; 10; 13]))
    |> List.map (fun code -> String.make 1 (Char.chr code)) |> String.concat "") ^ "\x7f"

let mixed_utf8 = "\xc3\xa9\xe2\x82\xac\xf0\x9f\x98\x80"

(* Expectations are stated as OCaml values, independently of the library reader and writer. *)
let expected_declaration = function
  | "no-environment" -> base
  | "one-environment" -> { base with environments = ["a"] }
  | "several-environments" -> { base with environments = ["a"; "a-"; "a0"; "b"] }
  | "escapes-and-utf8" -> { base with test = escaped_text ^ mixed_utf8 }
  | "name-bounds" ->
    let name = String.make 64 'a' in
    { base with backend = name; environments = ["a"; name];
      namespace = String.concat "." [name; name; name; String.make 60 'b'];
      scenario = name ^ ":" ^ name; test = String.make 246 't' ^ mixed_utf8 }
  | ("65535-bytes" | "65536-bytes") as name ->
    (* 158 bytes for the empty declaration, then 975 quoted names of 66 bytes
       with 974 spaces between them. The test name fills the remaining bytes. *)
    let length = if name = "65536-bytes" then 65_536 else 65_535 in
    { base with environments = List.init 975 (fun i -> Printf.sprintf "a%04d%s" i (String.make 59 'x'));
      test = String.make (1 + length - 158 - (975 * 66 + 974)) 't' }
  | name -> failwith ("no expected declaration for " ^ name)

let check_accepted name bytes =
  match read bytes with
  | Error message -> failwith ("refused: " ^ message)
  | Ok declaration ->
    let expected =
      if name = "integer-bounds" then begin
        let bound = 9_223_372_036_854_775_807L in
        List.iter (fun (key, actual) ->
          check (key ^ " differs from the documented bound") (Int64.of_int actual = bound))
          [":grace-ms", declaration.grace_ms; ":soft-deadline-ms", declaration.soft_deadline_ms;
           ":limits :memory-bytes", declaration.limits.memory_bytes;
           ":limits :processor-ms", declaration.limits.processor_ms];
        { base with grace_ms = declaration.grace_ms; soft_deadline_ms = declaration.soft_deadline_ms;
          limits = { depth = 10_000; memory_bytes = declaration.limits.memory_bytes;
            processor_ms = declaration.limits.processor_ms } }
      end else expected_declaration name
    in
    check "decoded declaration differs" (declaration = expected);
    equal_bytes bytes (print expected);
    equal_bytes bytes (print declaration)

let absolute_path first length =
  let first = first ^ String.make (255 - String.length first) 'x' in
  let remaining = length - 256 in
  let components = List.init ((remaining + 255) / 256) (fun i ->
    String.make (min 255 (remaining - i * 256 - 1)) 'x') in
  "/" ^ String.concat "/" (first :: components)

let expected_paths = function
  | "none" -> []
  | "one" -> ["/a"]
  | "several" -> ["/A"; "/a"; "/a\nb"; "/a/b"; "/\xff"]
  | "component-255-bytes" -> ["/" ^ String.make 255 'x']
  | "path-4094-bytes" -> [absolute_path "a" 4094]
  | "path-4095-bytes" -> [absolute_path "a" 4095]
  | ("1048575-bytes" | "1048576-bytes") as name ->
    let last = 4095 - String.length "test-host-paths 1\n" -
      (if name = "1048575-bytes" then 1 else 0) in
    List.init 256 (fun i -> absolute_path (Printf.sprintf "%03d" i)
      (if i < 255 then 4095 else last))
  | name -> failwith ("no expected host paths for " ^ name)

let check_paths name (bytes, expected_count) =
  let expected = expected_paths name in
  check "vector count differs from the fixture" (List.length expected = expected_count);
  match read_host_paths bytes with
  | Error message -> failwith ("refused: " ^ message)
  | Ok paths ->
    check "decoded paths differ" (paths = expected);
    equal_bytes bytes (print_host_paths expected);
    equal_bytes bytes (print_host_paths paths)

let check_refused read _name (bytes, message) =
  match read bytes with
  | Error actual -> text message actual
  | Ok _ -> failwith (Printf.sprintf "accepted: expected %S" message)

let () =
  check_vectors "declaration-accepted.tsv" declaration_fields check_accepted;
  check_vectors "declaration-refused.tsv" refused_fields (check_refused read);
  check_vectors "host-paths-accepted.tsv" paths_fields check_paths;
  check_vectors "host-paths-refused.tsv" refused_fields (check_refused read_host_paths);
  test "public length limits" (fun () ->
    check "declaration limit differs" (max_length = 65_536);
    check "host paths limit differs" (max_host_paths_length = 1_048_576));
  test "environment path boundaries" (fun () ->
    let prefix = String.concat "/" (List.init 15 (fun _ -> String.make 255 'a')) ^ "/" in
    List.iter (fun path -> check ("refused path of length " ^ string_of_int (String.length path))
      (is_environment_path path))
      ["."; "a"; "a/\xc3\xa9"; String.make 255 'a'; prefix ^ String.make 159 'b';
       prefix ^ String.make 160 'b'];
    List.iter (fun path -> check ("accepted invalid path of length " ^ string_of_int (String.length path))
      (not (is_environment_path path)))
      [""; "/a"; "a/"; "a//b"; "a/."; "a/.."; "a/\x00"; "a/\xff"; String.make 256 'a';
       prefix ^ String.make 161 'b']);
  Printf.printf "%d passed, %d failed\n%!" !passed !failed;
  if !failed <> 0 then exit 1
