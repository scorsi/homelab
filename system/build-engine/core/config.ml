open Common

type toolchain = { identity : string; launcher : string }
type config = {
  time : int64 option;
  memory : int64 option;
  tools : toolchain Map.t;
  environment : string Map.t;
}

let read file =
  let bad line = fail "config" "%s: malformed or duplicate line %d" file line in
  let data = try read file with Sys_error msg -> fail "config" "%s" msg in
  let lines =
    match List.rev (String.split_on_char '\n' data) with
    | "" :: rest -> List.rev rest
    | _ -> fail "config" "%s: missing final LF" file
  in
  let limit i str =
    if not (decimal str) then bad i;
    match Int64.of_string_opt ("0u" ^ str) with
    | Some n when n <> 0L -> Some n
    | _ -> bad i
  in
  (* This line format splits on ASCII SP, not on the build language's whitespace. *)
  let word s =
    s <> "" && not (String.exists (function '\t' | '\r' -> true | _ -> false) s)
  in
  let header = ref false in
  let cfg = List.fold_left (fun (i, c) text ->
      let updated =
        if String.contains text '\000' || not (String.is_valid_utf_8 text) then bad i
        else match String.split_on_char ' ' text with
          | ["build-engine-config"; "1"] when not !header -> header := true; c
          | ["eval-time-limit-ms"; n] when Option.is_none c.time -> {c with time = limit i n}
          | ["eval-memory-limit-bytes"; n] when Option.is_none c.memory -> {c with memory = limit i n}
          | "toolchain" :: key :: identity :: rest
            when word key && word identity && not (Map.mem key c.tools) ->
              let launcher = String.concat " " rest in
              if not (absolute launcher) then bad i;
              {c with tools = Map.add key {identity; launcher} c.tools}
          | "environment" :: key :: (_ :: _ as rest)
            when word key && not (String.contains key '=') && not (Map.mem key c.environment) ->
              {c with environment = Map.add key (String.concat " " rest) c.environment}
          | _ -> bad i
      in i + 1, updated)
      (1, {time = None; memory = None; tools = Map.empty; environment = Map.empty}) lines |> snd in
  if not !header then fail "config" "%s: missing build-engine-config 1" file;
  cfg
