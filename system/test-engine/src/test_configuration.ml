let ( / ) = Filename.concat

type identity = int * int

type t = {
  file : string;
  identity : identity;
  limits : Test_projects.limits;
  language_library : string;
  namespace_projects : string list;
  capabilities : (string * bool) list;
  hidden_paths : string list;
  hlab_build : string;
  build_config : string;
  hlab_package : string;
  package_config : string;
  store : string;
  index : string;
  passes : string;
  scratch : string;
  work : string;
}

type refusal = string * string

exception Refused of refusal

let config fmt = Printf.ksprintf (fun text -> raise (Refused ("config", text))) fmt

let system path code = "system", path ^ ": " ^ Unix.error_message code

let rec uninterrupted call =
  try call () with Unix.Unix_error (Unix.EINTR, _, _) -> uninterrupted call

(* [existing path call] is none when a part of the path does not exist. *)
let existing path call =
  match uninterrupted (fun () -> call path) with
  | found -> Some found
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
  | exception Unix.Unix_error (code, _, _) ->
      raise (Refused (system path code))

(* Where the path of something to hide leads. One that cannot be resolved covers nothing here; what
   is wrong with it is told in its turn, with the host paths. *)
let where_it_leads path =
  match uninterrupted (fun () -> Unix.realpath path) with
  | found -> Some found
  | exception Unix.Unix_error _ -> None

(* Where a path leads: its links are followed in the longest part of it that exists, and the rest
   follows as it is written. [dangling ()] is called for a link that leads nowhere. *)
let resolve ~dangling given =
  let rec go path =
    match existing given (fun _ -> Unix.realpath path) with
    | Some path -> path
    | None ->
        let above = go (Filename.dirname path) in
        match Filename.basename path with
        | "." -> above
        | ".." -> Filename.dirname above
        | name ->
            let found = above / name in
            (* A [..] after a part that does not exist may lead back to one that does. *)
            if found <> path then go found
            else begin
              (match existing given (fun _ -> Unix.lstat path) with
               | Some _ -> dangling ()
               | None -> ());
              path
            end in
  go given

let components path = List.filter (( <> ) "") (String.split_on_char '/' path)

(* Whether a path is a directory or lies inside it. *)
let is_inside directory path =
  let rec leads = function
    | [], _ -> true
    | name :: above, name' :: below -> String.equal name name' && leads (above, below)
    | _ :: _, [] -> false in
  leads (components directory, components path)

(* Whether a component of a path, or of a link that it goes through, is an entry in a directory:
   what is removed there takes the path away, wherever it leads. *)
let goes_through directory path =
  let rec go links path =
    let above = Filename.dirname path in
    above <> path
    && (go links above
        || match where_it_leads above, Unix.readlink path with
           | Some holder, target ->
               is_inside directory (holder / Filename.basename path)
               || links > 0
                  && go (links - 1)
                       (if Filename.is_relative target then holder / target else target)
           | None, _ -> false
           | exception Unix.Unix_error _ -> false) in
  go 40 path

(* A line of the configuration: its keyword, its path as it is written and where that leads. *)
type line = { keyword : string; given : string; at : string }

let leads_to_root configuration keyword path =
  "config", Printf.sprintf "%s: %s %s leads to /" configuration.file keyword path

(* The first fault of the kind of rules 3 and 4: neither directory is in the other. *)
let check_apart file line other =
  let refuse a b = config "%s: %s %s is inside %s %s" file a.keyword a.given b.keyword b.given in
  if is_inside other.at line.at then refuse line other;
  if is_inside line.at other.at || goes_through line.at other.given then refuse other line

(* Something that is read or run: the words that name it, its path as it is written, where that
   leads, what must be hidden for it, and which file it is, if there is one. *)
type protected = {
  words : string;
  written : string;
  leads_to : string;
  to_hide : string;
  is : identity option;
}

type verified = { passes : string; protected : protected list }

let identify path =
  match uninterrupted (fun () -> Unix.stat path) with
  | found -> Some (found.st_dev, found.st_ino)
  | exception Unix.Unix_error _ -> None

let check_covered hidden protected =
  List.iter (fun {words; to_hide; _} ->
      if not (List.exists (fun directory -> is_inside directory to_hide) hidden) then
        config "%s is not hidden: no hidden-path line covers it" words) protected

let check_rules ?work_at configuration ~workspace =
  let file = configuration.file in
  let directory (keyword, given) =
    let dangling () = config "%s: %s %s is a link that leads nowhere" file keyword given in
    let at = resolve ~dangling given in
    if components at = [] then raise (Refused (leads_to_root configuration keyword given));
    {keyword; given; at} in
  let store = directory ("store", configuration.store) in
  let index = directory ("index", configuration.index) in
  let passes = directory ("passes", configuration.passes) in
  let scratch = directory ("scratch", configuration.scratch) in
  let work = match work_at with
    | Some "/" -> raise (Refused (leads_to_root configuration "work" configuration.work))
    | Some at -> {keyword = "work"; given = configuration.work; at}
    | None -> directory ("work", configuration.work) in
  let workspace_at = resolve ~dangling:ignore workspace in
  List.iter (fun {keyword; given; at} ->
      if is_inside workspace_at at then
        config "%s: %s %s is inside the workspace %s" file keyword given workspace)
    [store; index; passes; scratch; work];
  let holds_no_workspace {keyword; given; at} =
    if is_inside at workspace_at then
      config "%s: the workspace %s is inside %s %s" file workspace keyword given in
  List.iter (check_apart file work) [store; index; passes; scratch];
  holds_no_workspace work;
  List.iter (check_apart file passes) [store; index; scratch];
  holds_no_workspace passes;
  (* What is read or run, each in its turn. One that is not there is left to whoever opens it. *)
  let outside_work words written ~hides =
    let leads_to = resolve ~dangling:ignore written in
    if is_inside work.at leads_to || goes_through work.at written then
      config "%s is inside work %s" words work.given;
    {words; written; leads_to; to_hide = hides leads_to; is = identify leads_to} in
  let line (keyword, written, hides) =
    outside_work (Printf.sprintf "%s: %s %s" file keyword written) written ~hides in
  let own = outside_work file file ~hides:Fun.id in
  let others = List.map line
      ["build-config", configuration.build_config, Fun.id;
       "package-config", configuration.package_config, Fun.id;
       "hlab-build", configuration.hlab_build, Filename.dirname;
       "hlab-package", configuration.hlab_package, Filename.dirname] in
  let protected = own :: others in
  if own.is <> Some configuration.identity then config "%s changed since it was read" file;
  check_covered (List.filter_map where_it_leads configuration.hidden_paths) protected;
  {passes = passes.at; protected}

let check_hidden configuration verified ~hidden =
  try
    List.iter (fun {words; written; leads_to; is; _} ->
        let now = where_it_leads written in
        if Option.is_some is && now <> Some leads_to || identify leads_to <> is then
          config "%s changed since it was checked" words) verified.protected;
    (* By the lines of the configuration alone, as they led when the list was made. *)
    let stated = List.filter_map where_it_leads configuration.hidden_paths in
    check_covered (List.filter (fun path -> List.mem path stated) hidden) verified.protected;
    Ok ()
  with Refused refusal -> Error refusal

let check ?work_at configuration ~workspace =
  match check_rules ?work_at configuration ~workspace with
  | verified -> Ok verified
  | exception Refused refusal -> Error refusal
