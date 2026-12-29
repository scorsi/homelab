let ( / ) = Filename.concat
let read_file path = In_channel.with_open_bin path In_channel.input_all

exception Mismatch of string

let mismatch ~expected ~seen =
  raise (Mismatch (Printf.sprintf "expected %s, saw %s" expected seen))

let equal ~field expected seen =
  if expected <> seen then
    mismatch
      ~expected:(Printf.sprintf "%s %S" field expected)
      ~seen:(Printf.sprintf "%S" seen)

(* Decode the TSV representation without using a format reader's helpers. *)
let hex encoded =
  let digit = function
    | '0' .. '9' as c -> Char.code c - Char.code '0'
    | 'a' .. 'f' as c -> Char.code c - Char.code 'a' + 10
    | _ -> mismatch ~expected:"lowercase hexadecimal" ~seen:"a non-hex digit"
  in
  let length = String.length encoded in
  if length = 0 || length mod 2 <> 0 then
    mismatch ~expected:"a nonempty even number of hexadecimal digits"
      ~seen:(string_of_int length);
  String.init (Int.div length 2) (fun index ->
    Char.chr ((digit encoded.[2 * index] lsl 4) lor digit encoded.[2 * index + 1]))

let vector_bytes = function "-" -> "" | encoded -> hex encoded

let with_fd path flags use =
  let descriptor = Unix.openfile path (Unix.O_CLOEXEC :: flags) 0o600 in
  Fun.protect ~finally:(fun () -> Unix.close descriptor) (fun () -> use descriptor)

let rec wait child =
  match Unix.waitpid [] child with
  | _, status -> status
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> wait child

let digest tool directory bytes =
  let input = directory / "hash-blob.in" in
  let output = directory / "hash-blob.out" in
  Out_channel.with_open_bin input (fun channel -> Out_channel.output_string channel bytes);
  let child =
    with_fd input [Unix.O_RDONLY] (fun stdin ->
      with_fd output [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] (fun stdout ->
        Unix.create_process_env tool [|tool; "hash-blob"|] [||] stdin stdout stdout))
  in
  let status = wait child in
  let printed = read_file output in
  (match status with
   | Unix.WEXITED 0 -> ()
   | Unix.WEXITED code | Unix.WSIGNALED code | Unix.WSTOPPED code ->
       mismatch ~expected:(tool ^ " hash-blob to exit 0")
         ~seen:(Printf.sprintf "status %d, output %S (%s)" code printed output));
  if String.length printed <> 68 ||
     not (String.starts_with ~prefix:"b3:" printed && String.ends_with ~suffix:"\n" printed)
  then mismatch ~expected:"one BLAKE3 blob ID from hash-blob" ~seen:(Printf.sprintf "%S" printed);
  hex (String.sub printed 3 64)

let accepted read bytes =
  match read bytes with
  | Ok value -> value
  | Error message -> mismatch ~expected:"the reader to accept" ~seen:("refusal: " ^ message)

let wrong_columns () =
  mismatch ~expected:"the documented vector columns" ~seen:"a different column count"

let refused read bytes = function
  | [_product_message] ->
      (match read bytes with
       | Error _ -> ()
       | Ok _ -> mismatch ~expected:"the reader to refuse" ~seen:"acceptance")
  | _ -> wrong_columns ()

let refusal_message read bytes = function
  | [message] ->
      (match read bytes with
       | Error actual -> equal ~field:"refusal message" message actual
       | Ok _ -> mismatch ~expected:("refusal: " ^ message) ~seen:"acceptance")
  | _ -> wrong_columns ()

let statement bytes = function
  | [class_word; reason] ->
      let value = accepted Format_statement.read bytes in
      let actual_class =
        match value.class_ with
        | Pass -> "pass"
        | Failure -> "failure"
        | Infrastructure_error -> "infrastructure-error"
        | Timeout -> "timeout"
      in
      equal ~field:"class" class_word actual_class;
      let expected_reason = if reason = "-" then None else Some (hex reason) in
      let describe = function None -> "no reason" | Some text -> Printf.sprintf "reason %S" text in
      if expected_reason <> value.reason then
        mismatch ~expected:(describe expected_reason) ~seen:(describe value.reason)
  | _ -> wrong_columns ()

let same_encoding expected seen =
  if expected <> seen then
    mismatch ~expected:"the committed encoding from the decoded fields"
      ~seen:"different bytes"

let run_key digest bytes = function
  | [key] ->
      ignore (accepted Format_run_key.read bytes);
      equal ~field:"run key" key (Format_run_key.key ~digest bytes)
  | _ -> wrong_columns ()

let rewrite_run_key bytes = function
  | [_key] -> same_encoding bytes (Format_run_key.write (accepted Format_run_key.read bytes))
  | _ -> wrong_columns ()

let pass_entry digest bytes = function
  | [key; count] ->
      let value = accepted (Format_pass_entry.read ~digest) bytes in
      equal ~field:"pass key" key value.key;
      equal ~field:"file count" count (string_of_int (List.length value.files))
  | _ -> wrong_columns ()

(* reuse.md, "Pass entry": exercise the same field writers that passes uses. *)
let rewrite_pass_entry digest bytes = function
  | [_key; _count] ->
      let value = accepted (Format_pass_entry.read ~digest) bytes in
      let key =
        match Format_text.of_hex value.key with
        | Some key when String.length key = 32 -> key
        | _ -> mismatch ~expected:"a 32-byte key in hexadecimal" ~seen:(Printf.sprintf "%S" value.key)
      in
      let buffer = Buffer.create (String.length bytes) in
      Format_binary.add_header buffer ~kind:2 ~version:Format_binary.pass_entry_version;
      Buffer.add_string buffer key;
      Format_binary.add_list buffer
        (fun buffer (name, reference) ->
          Format_binary.add_bstr buffer name;
          Format_binary.add_reference buffer reference)
        value.files;
      let body = Buffer.contents buffer in
      same_encoding bytes (body ^ digest body)
  | _ -> wrong_columns ()

let report bytes = function
  | [count; finished] ->
      let value = accepted Format_report.read bytes in
      equal ~field:"event count" count (string_of_int (List.length value.events));
      equal ~field:"finished flag" finished (if value.finished then "finished" else "unfinished")
  | _ -> wrong_columns ()

let host_paths bytes = function
  | [count] ->
      let paths = accepted Format_host_paths.read bytes in
      equal ~field:"path count" count (string_of_int (List.length paths));
      same_encoding bytes
        ("test-host-paths 1\n" ^ String.concat "" (List.map (fun path -> path ^ "\000") paths))
  | _ -> wrong_columns ()

let case name path check =
  let run ~shared:_ directory =
    let rows = String.split_on_char '\n' (read_file path) in
    let rows =
      match List.rev rows with
      | "" :: (_ :: _ as rows) -> List.rev rows
      | _ ->
          Suite.fail ~expected:"a nonempty, LF-terminated TSV file"
            ~seen:"empty file or missing final LF" ~evidence:path
    in
    let failures =
      List.mapi (fun index row ->
        match String.split_on_char '\t' row with
        | name :: encoded :: fields when name <> "" ->
            (match check directory (vector_bytes encoded) fields with
             | () -> None
             | exception Mismatch message ->
                 Some (Printf.sprintf "line %d (%s): %s" (index + 1) name message))
        | _ -> Some (Printf.sprintf "line %d: missing vector name or bytes" (index + 1)))
        rows |> List.filter_map Fun.id
    in
    if failures <> [] then
      Suite.fail ~expected:"every vector to match"
        ~seen:("\n" ^ String.concat "\n" failures) ~evidence:path
  in
  { Suite.name; run }

let cases = function
  | [tool; sources] ->
      let engine = sources / "test-engine" / "tests" / "vectors" in
      let runner = sources / "test-runner" / "tests" / "vectors" in
      let plain name path check = case name path (fun _ -> check) in
      [plain "statement reads its accepted vectors" (engine / "statement-accepted.tsv") statement;
       plain "statement refuses its refused vectors" (engine / "statement-refused.tsv")
         (refused Format_statement.read);
       case "run key reads its vectors" (engine / "key.tsv")
         (fun directory -> run_key (digest tool directory));
       plain "run key refuses its refused vectors" (engine / "key-refused.tsv")
         (refusal_message Format_run_key.read);
       case "pass entry reads its vectors" (engine / "pass-entry.tsv")
         (fun directory -> pass_entry (digest tool directory));
       case "pass entry refuses its refused vectors" (engine / "pass-entry-refused.tsv")
         (fun directory -> refusal_message (Format_pass_entry.read ~digest:(digest tool directory)));
       plain "report reads its accepted vectors" (runner / "report-accepted.tsv") report;
       plain "report refuses its refused vectors" (runner / "report-refused.tsv")
         (refused Format_report.read);
       plain "host paths reads its accepted vectors" (runner / "host-paths-accepted.tsv") host_paths;
       plain "host paths refuses its refused vectors" (runner / "host-paths-refused.tsv")
         (refused Format_host_paths.read);
       plain "run key writes its vectors again" (engine / "key.tsv") rewrite_run_key;
       case "pass entry writes its vectors again" (engine / "pass-entry.tsv")
         (fun directory -> rewrite_pass_entry (digest tool directory))]
  | _ -> invalid_arg "formats requires CAS-TEST-TOOL and SOURCES"

let suite = { Suite.name = "formats"; arguments = ["CAS-TEST-TOOL"; "SOURCES"]; cases }
