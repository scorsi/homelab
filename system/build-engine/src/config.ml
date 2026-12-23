open Common

type config = {
  time : int64 option;
  memory : int64 option;
  depth : int option;
  language_library : string;
  namespace_projects : string list;  (* in the order of the lines *)
  toolchain_roots : string Map.t;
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
  (* The depth up to which the language guarantees that the host does not fail. *)
  let depth i str =
    if not (decimal str) then bad i;
    match int_of_string_opt str with
    | Some n when n >= 1 && n <= 10000 -> Some n
    | _ -> bad i
  in
  (* This line format splits on ASCII SP, not on the build language's whitespace. *)
  let word s =
    s <> "" && not (String.exists (function '\t' | '\r' -> true | _ -> false) s)
  in
  let header = ref false and library = ref None in
  let cfg = List.fold_left (fun (i, c) text ->
      let updated =
        if String.contains text '\000' || not (String.is_valid_utf_8 text) then bad i
        else match String.split_on_char ' ' text with
          | ["build-engine-config"; "3"] when not !header -> header := true; c
          | ["eval-time-limit-ms"; n] when Option.is_none c.time -> {c with time = limit i n}
          | ["eval-memory-limit-bytes"; n] when Option.is_none c.memory -> {c with memory = limit i n}
          | ["eval-depth-limit"; n] when Option.is_none c.depth -> {c with depth = depth i n}
          (* A relative path is a package path, resolved in each workspace. *)
          | "language-library" :: rest when Option.is_none !library ->
              let path = String.concat " " rest in
              if not (absolute path || Lexical.relative path) then bad i;
              library := Some path;
              c
          | "namespace-project" :: rest ->
              let path = String.concat " " rest in
              if not (absolute path) || List.mem path c.namespace_projects then bad i;
              {c with namespace_projects = path :: c.namespace_projects}
          | "toolchain-root" :: key :: rest
            when Lexical.name key && not (Map.mem key c.toolchain_roots) ->
              let root = String.concat " " rest in
              if not (absolute root) then bad i;
              {c with toolchain_roots = Map.add key root c.toolchain_roots}
          | "environment" :: key :: (_ :: _ as rest)
            when word key && not (String.contains key '=') && not (Map.mem key c.environment) ->
              {c with environment = Map.add key (String.concat " " rest) c.environment}
          | _ -> bad i
      in i + 1, updated)
      (1, {time = None; memory = None; depth = None; language_library = ""; namespace_projects = [];
           toolchain_roots = Map.empty; environment = Map.empty}) lines |> snd in
  if not !header then fail "config" "%s: missing build-engine-config 3" file;
  match !library with
  | None -> fail "config" "%s: missing language-library" file
  | Some language_library ->
      {cfg with language_library; namespace_projects = List.rev cfg.namespace_projects}
