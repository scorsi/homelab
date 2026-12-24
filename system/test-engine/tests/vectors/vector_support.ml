open Test_support

let hex_digit = function
  | '0' .. '9' as digit -> Char.code digit - Char.code '0'
  | 'a' .. 'f' as digit -> Char.code digit - Char.code 'a' + 10
  | digit -> failwith (Printf.sprintf "invalid lowercase hexadecimal digit %C" digit)

let unhex = function
  | "-" -> ""
  | hex ->
    let length = String.length hex in
    check "hex field must be nonempty and have even length" (length > 0 && length mod 2 = 0);
    String.init Stdlib.(length / 2) (fun i ->
      Char.chr ((hex_digit hex.[2 * i] lsl 4) lor hex_digit hex.[2 * i + 1]))

let read_vectors file convert =
  let contents = read ("tests/vectors" / file) in
  match List.rev (String.split_on_char '\n' contents) with
  | "" :: (_ :: _ as lines) ->
    let previous = ref "" in
    List.mapi (fun index line ->
      try
        match String.split_on_char '\t' line with
        | name :: fields ->
          check "vector names are not in strictly increasing bytewise order"
            (String.compare !previous name < 0);
          previous := name;
          name, convert fields
        | [] -> failwith "missing vector name"
      with Failure message -> failwith (Printf.sprintf "%s:%d: %s" file (index + 1) message)
    ) (List.rev lines)
  | _ -> failwith (file ^ ": empty fixture or missing final LF")

let refused_fields = function
  | [bytes; message] when message <> "" -> unhex bytes, message
  | _ -> failwith "expected bytes and a refusal message"

let check_vectors file convert check_vector =
  let rows = ref [] in
  test file (fun () -> rows := read_vectors file convert);
  List.iter (fun (name, row) -> test (file ^ ": " ^ name) (fun () -> check_vector name row)) !rows
