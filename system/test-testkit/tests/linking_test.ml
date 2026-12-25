(* Inspect literal :links vectors without evaluating build.sexp or linking its language. *)
let tokens text =
  let length = String.length text in
  let delimiter = function
    | ' ' | '\t' | '\r' | '\n' | '(' | ')' | '[' | ']' | '{' | '}' | ';' | '"' -> true
    | _ -> false
  in
  let rec comment i =
    if i = length || text.[i] = '\n' then i else comment (i + 1)
  in
  let rec quoted i =
    if i >= length then failwith "unterminated string in build.sexp";
    match text.[i] with
    | '"' -> i + 1
    | '\\' -> quoted (i + 2)
    | _ -> quoted (i + 1)
  in
  let rec atom i =
    if i = length || delimiter text.[i] then i else atom (i + 1)
  in
  let rec scan i reversed =
    if i = length then List.rev reversed
    else
      match text.[i] with
      | ' ' | '\t' | '\r' | '\n' -> scan (i + 1) reversed
      | ';' -> scan (comment (i + 1)) reversed
      | c ->
          let next =
            match c with
            | '"' -> quoted (i + 1)
            | '(' | ')' | '[' | ']' | '{' | '}' -> i + 1
            | _ -> atom (i + 1)
          in
          scan next (String.sub text i (next - i) :: reversed)
  in
  scan 0 []

let check_links text =
  let rec check seen = function
    | ":links" :: "[" :: "]" :: rest
    | ":links" :: "[" :: "trace-library" :: "]" :: rest -> check true rest
    | ":links" :: "[" :: rest ->
        let labels = List.take_while (fun token -> token <> "]") rest in
        failwith (":links must be [] or [trace-library], found [" ^ String.concat " " labels ^ "]")
    | ":links" :: _ -> failwith ":links must be a literal vector"
    | _ :: rest -> check seen rest
    | [] -> if not seen then failwith "no :links field found"
  in
  check false (tokens text)

let () =
  let name = "build.sexp links only trace-library" in
  match check_links (In_channel.with_open_bin "build.sexp" In_channel.input_all) with
  | () -> Printf.printf "PASS %s\n1 passed, 0 failed\n%!" name
  | exception error ->
      Printf.printf "FAIL %s\n0 passed, 1 failed\n%!" name;
      Printf.eprintf "build.sexp: %s\n%!" (Printexc.to_string error);
      exit 1
