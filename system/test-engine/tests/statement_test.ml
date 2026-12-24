open Test_statement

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

let class_of_text = function
  | "pass" -> Pass
  | "failure" -> Failure
  | "infrastructure-error" -> Infrastructure_error
  | "timeout" -> Timeout
  | name -> failwith (Printf.sprintf "unknown class field %S" name)

let hex_digit = function
  | '0' .. '9' as digit -> Char.code digit - Char.code '0'
  | 'a' .. 'f' as digit -> Char.code digit - Char.code 'a' + 10
  | digit -> failwith (Printf.sprintf "invalid lowercase hexadecimal digit %C" digit)

let unhex hex =
  let length = String.length hex in
  check "hex field must be nonempty and have even length" (length > 0 && length mod 2 = 0);
  String.init (length / 2) (fun i ->
    Char.chr ((hex_digit hex.[2 * i] lsl 4) lor hex_digit hex.[2 * i + 1]))

let valid_name name =
  name <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) name

let read_vectors file convert =
  let path = Filename.concat "tests/vectors" file in
  let contents = In_channel.with_open_bin path In_channel.input_all in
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

let accepted_fields = function
  | [bytes; class_text; reason_hex] ->
    let reason = if reason_hex = "-" then None else Some (unhex reason_hex) in
    unhex bytes, { class_ = class_of_text class_text; reason }
  | _ -> failwith "expected four tab-separated fields"

let refused_fields = function
  | [bytes; message] ->
    check "message must be nonempty printable ASCII"
      (message <> "" && String.for_all (fun byte -> byte >= ' ' && byte <= '~') message);
    (if bytes = "-" then "" else unhex bytes), message
  | _ -> failwith "expected three tab-separated fields"

let check_vectors file convert check_vector =
  let rows = ref [] in
  test file (fun () -> rows := read_vectors file convert);
  List.iter (fun (name, row) -> test name (fun () -> check_vector row)) !rows

let check_accepted (bytes, expected) =
  match parse bytes with
  | Error message -> failwith ("refused: " ^ message)
  | Ok statement ->
    check "class differs" (statement.class_ = expected.class_);
    check "reason differs" (statement.reason = expected.reason);
    text bytes (print statement)

let check_refused (bytes, expected) =
  match parse bytes with
  | Error message -> text expected message
  | Ok _ -> failwith (Printf.sprintf "accepted: expected %S" expected)

let print_refuses statement =
  match print statement with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "print accepted an invalid value"

let () =
  check_vectors "statement-accepted.tsv" accepted_fields check_accepted;
  check_vectors "statement-refused.tsv" refused_fields check_refused;
  test "public statement limit" (fun () -> check "expected 4096 bytes" (max_length = 4096));
  List.iter (fun (class_, name, status) ->
    test ("class name and exit status: " ^ name) (fun () ->
      text name (class_name class_);
      check "wrong exit status" (exit_status class_ = status)))
    [Pass, "pass", 0; Failure, "failure", 1;
     Infrastructure_error, "infrastructure-error", 1; Timeout, "timeout", 1];
  List.iter (fun (name, class_, reason) ->
    test ("print rejects " ^ name) (fun () -> print_refuses { class_; reason = Some reason }))
    ["a reason on pass", Pass, "x";
     "an empty reason", Failure, "";
     "invalid UTF-8", Failure, "\xc0\xaf";
     "a control byte", Failure, "\x7f";
     "a line feed", Failure, "one\ntwo"];
  List.iter (fun (class_, name) ->
    test ("print rejects " ^ name ^ " at 4097 bytes") (fun () ->
      let overhead = String.length ("test-statement 1\nclass " ^ name ^ "\nreason \n") in
      print_refuses { class_; reason = Some (String.make (4097 - overhead) 'x') }))
    [Failure, "failure"; Infrastructure_error, "infrastructure-error"; Timeout, "timeout"];
  Printf.printf "%d passed, %d failed\n%!" !passed !failed;
  if !failed <> 0 then exit 1
