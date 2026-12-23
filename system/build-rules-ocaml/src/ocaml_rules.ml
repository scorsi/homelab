open Common
open Declaration

type kind = Library | Binary | Test
let rules = ["ocaml-library", Library; "ocaml-binary", Binary; "ocaml-test", Test]
let kind target = List.assoc (rule target) rules

let ordered = Sequence {unique = true}
let srcs = field "srcs" Sources
let links = field "links" (Dependencies ordered)
let flags = field "flags" (Texts (Enum ["-g"; "-opaque"; "-no-keep-locs"], ordered))
let c_stubs = field "c-stubs" Sources
let c_flags = field "c-flags" (Texts (Enum C_abi.compile_flags, ordered))
let archive = field "archive" (Text Leaf)
let output = field "output" (Text Leaf)
let distribution = field "distribution" (Symbol (Enum ["none"; "relocatable"]))
let test_executable = field "executable" (Symbol (Enum ["internal"; "restorable"]))
let run_srcs = field "run-srcs" Sources
let stdlib_libraries = field "stdlib-libraries" (Texts (Enum ["unix"], ordered))
let c_link_flags = field "c-link-flags" (Texts (Enum C_abi.link_flags, ordered))
let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
let letters = upper ^ "abcdefghijklmnopqrstuvwxyz"
let tail = letters ^ "0123456789_'"
let wrap_symbols = field "wrap-symbols"
    (Texts (Identifier {first = letters ^ "_"; rest = letters ^ "_0123456789"; max_length = 255}, ordered))
let schemas =
  let common = [Field srcs; Field links; Field flags; Field stdlib_libraries] in
  let stubs = [Field c_stubs; Field c_flags] in
  let linking = Field c_link_flags :: common in
  List.map (fun (rule, kind) ->
      schema ~rule (match kind with Library -> Field archive :: stubs @ common
        | Binary -> Field output :: Field distribution :: linking
        | Test -> Field run_srcs :: Field wrap_symbols :: Field test_executable :: stubs @ linking)) rules
let get target field = Option.get (Declaration.get target field)

let select target : Rule.selection =
  let stubs = if kind target = Binary then [] else get target c_stubs in
  {sources = ("compile", get target srcs) :: ("stubs", stubs) ::
     (if kind target = Test then ["run", get target run_srcs] else []);
   dependencies = get target links}

type unit_sources = { stem : string; impl : string option; intf : string option }

exception Invalid of string
let reject fmt = Printf.ksprintf (fun message -> raise (Invalid message)) fmt
let checked f = try Ok (f ()) with Invalid message -> Error message

let valid_name first name =
  String.length name > 0 && String.length name <= 255 && String.contains first name.[0] &&
  String.for_all (String.contains tail) name

let units paths =
  if paths = [] then reject "OCaml target requires at least one module";
  List.fold_left (fun units path ->
      (* Keep the compiler's textual report unambiguous: no whitespace,
         Makefile metacharacters, or path separators inside a component. *)
      if not (String.for_all (fun c -> String.contains (tail ^ "/.-") c) path) then
        reject "unsupported OCaml module path %S" path;
      let suffix = Filename.extension path in
      if suffix <> ".ml" && suffix <> ".mli" then reject "expected a .ml or .mli file: %s" path;
      let stem = Filename.remove_extension path in
      let base = Filename.basename stem in
      if not (valid_name letters base) then reject "invalid OCaml module basename %s" path;
      let name = String.capitalize_ascii base in
      let unit = match Map.find_opt name units with
        | None -> {stem; impl = None; intf = None}
        | Some unit when unit.stem = stem -> unit
        | Some unit -> reject "OCaml module %s is defined by both %s and %s" name unit.stem stem in
      let unit = match suffix, unit.impl, unit.intf with
        | ".ml", None, _ -> {unit with impl = Some path}
        | ".mli", _, None -> {unit with intf = Some path}
        | _ -> reject "duplicate OCaml module source %s" path in
      Map.add name unit units) Map.empty paths

let interface unit = match unit.intf with Some path -> path | None -> Option.get unit.impl

let cmi = Artifact.Specific ("ocaml", "cmi")
let cmx = Artifact.Specific ("ocaml", "cmx")
let opaque_cmx = Artifact.Specific ("ocaml", "opaque-cmx")
let obj = Artifact.Specific ("ocaml", "object")
let cmxa = Artifact.Specific ("ocaml", "cmxa")
let native_archive = Artifact.Specific ("ocaml", "archive")
let is_cmi (spec : Artifact.spec) = spec.kind = cmi
let unit_artifact (spec : Artifact.spec) = List.mem spec.kind [cmi; cmx; opaque_cmx; obj]
let forward target (spec : Artifact.spec) = kind target = Library && List.mem spec.kind [cmi; cmx; opaque_cmx]
let opaque target = List.mem "-opaque" (get target flags)

let spec unit role extension kind : Artifact.spec =
  {name = Filename.basename unit.stem ^ extension; kind; role; abi = None; executable = false;
   requirements = []}

let artifacts target units =
  let native = if opaque target then opaque_cmx else cmx in
  Map.bindings units |> List.concat_map (fun (name, unit) ->
      (spec unit name ".cmi" cmi, interface unit) ::
      (match unit.impl with
       | None -> []
       | Some impl -> [spec unit name ".cmx" native, impl; spec unit name ".o" obj, impl]))
  |> List.sort (fun ((a : Artifact.spec), _) (b, _) -> String.compare a.name b.name)

let named name kind role executable : Artifact.spec =
  {name; kind; role; abi = None; executable; requirements = []}

let archives target =
  let stem = get target archive in
  [named (stem ^ ".a") native_archive stem false; named (stem ^ ".cmxa") cmxa stem false]

let relocatable target = kind target = Binary && get target distribution = "relocatable"
let loader = "ld-linux-x86-64.so.2"
let libc = "libc.so.6"
let libm = "libm.so.6"
let real_name name = name ^ "-real"
let shell = "/bin/sh"

let distribution_files name =
  let runtime = Artifact.Specific ("ocaml", "distribution-runtime") in
  named (real_name name) (Specific ("ocaml", "distribution-elf")) name false ::
    List.map (fun member -> named member runtime member (member = loader)) [loader; libc; libm]

(* The launcher is the one file of a distribution that is started. Its script runs under [shell]
   and refuses to start without the four other files beside it. *)
let launcher_requirements name =
  List.sort Artifact.compare_requirement
    (Artifact.Capability {name = Artifact.posix_shell; path = shell} ::
     List.map (fun (member : Artifact.spec) -> Artifact.Beside member.name) (distribution_files name))

let executable target =
  let name = match kind target with Binary -> get target output | Test -> "test" | Library -> assert false in
  let requirements = if relocatable target then launcher_requirements name else [] in
  {(named name Executable name true) with requirements}

let logs () = List.map (fun name -> named name Log name false) ["stderr"; "stdout"]
let restorable target = get target test_executable = "restorable"

let exports target ~sources =
  match kind target with
  | Binary ->
      let exe = executable target in
      let members = if relocatable target then distribution_files exe.name else [] in
      List.sort (fun (a : Artifact.spec) b -> String.compare a.name b.name) (exe :: members)
  | Test -> logs () @ (if restorable target then [executable target] else [])
  | Library ->
      match checked (fun () -> artifacts target (units (List.assoc "compile" sources))) with
      | Ok outputs -> List.sort (fun (a : Artifact.spec) b -> String.compare a.name b.name)
                        (archives target @ List.map fst outputs)
      | Error _ -> [] (* [check] reports the source error with the target label. *)

type linked_unit = { producer : string; relation : Rule.relation; artifacts : Rule.dependency list }
type environment = {
  units : unit_sources Map.t;
  modules : string Map.t;
  enabled_libraries : Set.t;
  linked : linked_unit Map.t;
}

let linked_units units dependencies =
  let linked = List.fold_left (fun names ({spec; producer; relation; _} as dep : Rule.dependency) ->
      if not (valid_name upper spec.role) then reject "invalid OCaml module role %s from %s" spec.role producer;
      if Map.mem spec.role units then
        reject "OCaml module %s from %s collides with another module" spec.role producer;
      Map.update spec.role (function
          | None -> Some {producer; relation; artifacts = [dep]}
          | Some linked when linked.producer = producer &&
                             not (List.exists (fun (other : Rule.dependency) -> other.spec.kind = spec.kind)
                                    linked.artifacts) ->
              Some {linked with artifacts = dep :: linked.artifacts}
          | Some _ -> reject "OCaml module %s from %s collides with another linked module" spec.role producer) names)
    Map.empty (List.filter (fun (dep : Rule.dependency) -> unit_artifact dep.spec) dependencies) in
  Map.iter (fun name linked ->
      if not (List.exists (fun (dep : Rule.dependency) -> dep.spec.kind = cmi) linked.artifacts) then
        reject "OCaml module %s from %s has no interface artifact" name linked.producer) linked;
  linked

let environment target paths dependencies libraries =
  let units = units paths in
  let linked = linked_units units dependencies in
  let enabled_libraries = Set.of_list ("stdlib" :: get target stdlib_libraries) in
  Set.iter (fun library ->
      if not (Map.mem library libraries) then
        reject "OCaml toolchain does not declare library %s" library) enabled_libraries;
  let modules = Map.fold (fun library names modules ->
      Set.fold (fun name modules -> Map.add name library modules) names modules) libraries Map.empty in
  let check name _ =
    if Map.mem name modules then reject "OCaml module %s collides with a toolchain library module" name in
  Map.iter check units;
  Map.iter check linked;
  {units; modules; enabled_libraries; linked}

let headers = List.filter (fun (dep : Rule.dependency) -> C_abi.is_header dep.spec)

let stub_stem path = Filename.basename (Filename.remove_extension path)
let stub_name path = "c-stub-" ^ stub_stem path ^ ".o"

let require_distinct what names =
  if List.length names <> Set.cardinal (Set.of_list names) then reject "%s must be distinct" what

let archive_key (dep : Rule.dependency) = dep.producer, dep.spec.role

let check target ~sources ~dependencies =
  checked (fun () ->
      let units = units (List.assoc "compile" sources) in
      ignore (linked_units units dependencies);
      let stubs = List.assoc "stubs" sources in
      List.iter (fun path ->
          if Filename.extension path <> ".c" || not (Lexical.leaf (stub_stem path)) then
            reject "expected a .c stub source with a non-empty basename: %s" path) stubs;
      require_distinct "C stub basenames" (List.map stub_name stubs);
      if kind target <> Binary && stubs = [] && get target c_flags <> [] then reject "C compile flags require C stubs";
      require_distinct "linked C header basenames"
        (List.map (fun (dep : Rule.dependency) -> dep.spec.name) (headers dependencies));
      if not (Map.exists (fun _ unit -> Option.is_some unit.impl) units) then
        reject "OCaml target requires at least one .ml implementation";
      List.iter (fun ({spec; producer; _} : Rule.dependency) ->
          if not (unit_artifact spec || spec.kind = cmxa || spec.kind = native_archive ||
                  (stubs <> [] && C_abi.is_header spec) ||
                  (kind target <> Library && C_abi.is_archive spec)) then
            reject "cannot link %s: incompatible artifact %s" producer spec.name) dependencies;
      match kind target with
      | Library ->
          let names = List.map (fun (spec : Artifact.spec) -> spec.name) (exports target ~sources) in
          if names <> List.sort_uniq String.compare names then reject "OCaml archive and unit output names collide"
      | Binary | Test ->
          List.iter (fun (dep : Rule.dependency) ->
              if dep.spec.kind = cmxa && not (List.exists (fun (other : Rule.dependency) ->
                  other.spec.kind = native_archive && archive_key other = archive_key dep) dependencies) then
                reject "OCaml archive %s from %s has no native companion" dep.spec.name dep.producer) dependencies)

let mount path = "work/" ^ path

let records paths report =
  let expected = Map.of_list (List.map (fun path -> mount path, path) paths) in
  let lines = match List.rev (String.split_on_char '\n' report) with
    | "" :: rest -> List.rev rest
    | _ -> reject "malformed OCaml report: missing final LF" in
  let declared = List.fold_left (fun declared line ->
      match String.split_on_char ':' line with
      | [source; names] ->
          let path = match Map.find_opt source expected with
            | Some path -> path
            | None -> reject "malformed OCaml report: unexpected source %S" source in
          if Map.mem path declared then reject "malformed OCaml report: duplicate record for %s" path;
          let names =
            match names with
            | "" -> []
            | names when names.[0] = ' ' -> String.split_on_char ' ' names |> List.tl
            | _ -> reject "malformed OCaml report: expected a space before module names for %s" path in
          let deps = List.fold_left (fun deps name ->
              if not (valid_name upper name) || Set.mem name deps then
                reject "malformed OCaml report: invalid or duplicate module %S for %s" name path;
              Set.add name deps) Set.empty names in
          Map.add path deps declared
      | _ -> reject "malformed OCaml report: expected one source record per line") Map.empty lines in
  List.iter (fun path ->
      if not (Map.mem path declared) then reject "malformed OCaml report: missing record for %s" path) paths;
  declared

let order edges =
  let ready, remaining, users = Map.fold (fun source deps (ready, remaining, users) ->
      let users = Set.fold (fun dep users ->
          Map.update dep (function None -> Some [source] | Some xs -> Some (source :: xs)) users) deps users in
      if Set.is_empty deps then Set.add source ready, remaining, users
      else ready, Map.add source (Set.cardinal deps) remaining, users) edges
      (Set.empty, Map.empty, Map.empty) in
  let cycle remaining =
    let rec walk seen rev source =
      if Set.mem source seen then
        let cycle = List.rev rev |> List.drop_while ((<>) source) in
        reject "OCaml module dependency cycle: %s" (String.concat " -> " (cycle @ [source]))
      else
        let next = Set.filter (fun dep -> Map.mem dep remaining) (Map.find source edges) |> Set.min_elt in
        walk (Set.add source seen) (source :: rev) next in
    walk Set.empty [] (fst (Map.min_binding remaining))
  in
  let rec loop ready remaining rev =
    match Set.min_elt_opt ready with
    | None when Map.is_empty remaining -> List.rev rev
    | None -> cycle remaining
    | Some source ->
        let ready, remaining = List.fold_left (fun (ready, remaining) user ->
            let count = Map.find user remaining - 1 in
            if count = 0 then Set.add user ready, Map.remove user remaining
            else ready, Map.add user count remaining)
            (Set.remove source ready, remaining) (Option.value ~default:[] (Map.find_opt source users)) in
        loop ready remaining ((source, Set.elements (Map.find source edges)) :: rev)
  in
  loop ready remaining []

let owners units =
  Map.fold (fun role unit owners ->
      List.fold_left (fun owners path -> Map.add path (role, unit) owners)
        owners (Option.to_list unit.intf @ Option.to_list unit.impl)) units Map.empty

let own_interface unit path = if unit.impl = Some path then unit.intf else None

let interface_edges env owners references =
  Map.mapi (fun path names ->
      let _, unit = Map.find path owners in
      let own = match own_interface unit path with None -> Set.empty | Some intf -> Set.singleton intf in
      Set.fold (fun name deps ->
          match Map.find_opt name env.units with
          | Some unit -> Set.add (interface unit) deps
          | None when Map.mem name env.modules ->
              let library = Map.find name env.modules in
              if not (Set.mem library env.enabled_libraries) then
                reject "%s: OCaml module %s requires %S in #:stdlib-libraries" path name library;
              deps
          | None when Option.fold ~none:false ~some:(fun linked -> linked.relation = Rule.Direct)
                          (Map.find_opt name env.linked) -> deps
          | None -> reject "%s: unknown OCaml module %s" path name) names own) references

let prepare target ~libraries ~sources ~dependencies report =
  let paths = List.assoc "compile" sources in
  let env = environment target paths dependencies libraries in
  let owners = owners env.units and references = records paths report in
  let edges = interface_edges env owners references in
  let ordered = order edges in
  env, owners, references, edges, ordered

let dependency_graph target ~libraries ~sources ~dependencies report =
  checked (fun () ->
      let _, _, _, _, ordered = prepare target ~libraries ~sources ~dependencies report in
      ordered)

let native_edges target env owners references edges =
  if opaque target then edges
  else Map.mapi (fun path deps ->
      let _, unit = Map.find path owners in
      if unit.impl <> Some path then deps
      else Set.fold (fun name deps ->
          match Map.find_opt name env.units with
          | Some {impl = Some impl; _} -> Set.add impl deps
          | _ -> deps) (Map.find path references) deps) edges

(* A compiled signature may expose types from one of its own imports. Follow
   the local interface graph to mount those CMIs, without following CMXs. *)
let interface_imports references owners ordered =
  List.fold_left (fun all (path, deps) ->
      let names = List.fold_left (fun names dep ->
          let name, _ = Map.find dep owners in
          Set.add name (Set.union names (Map.find dep all))) (Map.find path references) deps in
      Map.add path names all) Map.empty ordered

let action_id ordinal unit path =
  let prefix = if unit.intf = Some path then "mli-" else "ml-" in
  let base = Filename.basename unit.stem |> String.uncapitalize_ascii in
  let id = prefix ^ base in
  if Lexical.name id then id else prefix ^ string_of_int ordinal

let stdlib_dir env name =
  match Map.find_opt name env.modules with
  | Some library when library <> "stdlib" -> Some ("+" ^ library)
  | _ -> None

let literal text = [Action.Literal text]
let output_name name = [Action.Output_name name]
let dependency_mount (dep : Rule.dependency) = Rule.Dependency dep.slot

let shell_quote text = "'" ^ String.concat "'\\''" (String.split_on_char '\'' text) ^ "'"

let launcher_script name =
  (* glibc splits the search list before expanding $ORIGIN. A literal $dir
     value would not work in directories containing ':' or ';'. *)
  Printf.sprintf {|#!%s
set -eu
case "$0" in /*) path=$0 ;; *) path=./$0 ;; esac
dir=${path%%/*}
dir=${dir:-/}
unset LD_LIBRARY_PATH LD_AUDIT LD_PRELOAD
for file in %s %s %s %s; do
    if [ ! -f "$dir/$file" ]; then
        printf '%%s: missing distribution file: %%s\n' "$0" "$file" >&2
        exit 1
    fi
done
exec "$dir/%s" --inhibit-cache --glibc-hwcaps-mask '' --argv0 "$0" --library-path '$ORIGIN' "$dir/"%s "$@"|}
    shell (shell_quote loader) (shell_quote libc) (shell_quote libm) (shell_quote (real_name name))
    loader (shell_quote (real_name name))

let operation program argv cwd stdout stderr outputs : Action.operation =
  {steps = [{program; argv; cwd; stdin = Null; stdout; stderr}]; outputs}

let produces specs = List.map (fun (spec : Artifact.spec) -> spec, Action.File ("out" / spec.name)) specs

let stub_actions target paths dependencies =
  let headers = headers dependencies in
  let includes = List.map (fun (dep : Rule.dependency) -> Rule.mount_directory dep.slot) headers
      |> List.sort_uniq String.compare
      |> List.concat_map (fun dir -> [literal "-I"; literal dir]) in
  List.mapi (fun i path ->
      let name = stub_name path and id = "stub-" ^ string_of_int i in
      let spec = named name (Specific ("ocaml", "c-stub")) (stub_stem path) false in
      let argv = List.map literal (["--hlab-cc"; "-c"] @ get target c_flags) @ includes @
                 [literal "-o"; output_name name; [Action.Input_path (mount path)]] in
      let action : Rule.action =
        {id; trace_name = "ocaml-c-stub"; source_paths = [path]; consumed = List.map dependency_mount headers;
         operation = operation Launcher argv "." "stdout" "stderr" (produces [spec])} in
      let mount = "work/_stubs" / name in
      action, ([Action.Input_path mount], Rule.Produced (mount, (id, name)))) paths |> List.split

let implementation_order units references =
  Map.fold (fun _ unit order ->
      match unit.impl with
      | None -> order
      | Some path ->
          let deps = Set.fold (fun name deps ->
              match Map.find_opt name units with
              | Some {impl = Some impl; _} -> Set.add impl deps
              | _ -> deps) (Map.find path references) Set.empty in
          Map.add path deps order) units Map.empty |> order |> List.map fst

let compile target ~libraries ~sources ~dependencies ~exports report =
  let env, owners, references, edges, ordered = prepare target ~libraries ~sources ~dependencies report in
  let imported = interface_imports references owners ordered in
  let schedule = order (native_edges target env owners references edges) in
  let ids = Map.bindings owners |> List.mapi (fun i (path, (_, unit)) -> path, action_id i unit path) |> Map.of_list in
  let outputs = artifacts target env.units in
  let by_source = List.fold_left (fun by_source (spec, path) ->
      Map.update path (function None -> Some [spec] | Some specs -> Some (spec :: specs)) by_source)
    Map.empty outputs in
  let action (path, _) : Rule.action =
    let role, unit = Map.find path owners in
    let is_impl = unit.impl = Some path in
    let uses_cmx name = is_impl && Set.mem name (Map.find path references) in
    let dependency name =
      match Map.find_opt name env.units, Map.find_opt name env.linked with
      | Some other, _ ->
          let mount_output dir ((spec : Artifact.spec), producer) =
            dir, Rule.Produced (dir / spec.name, (Map.find producer ids, spec.name)) in
          let own = name = role && Option.is_some (own_interface unit path) in
          let dir = if own then Filename.dirname (mount path) else "work/_outputs" / name in
          mount_output dir (spec other name ".cmi" cmi, interface other) ::
          (match other.impl with
           | Some impl when uses_cmx name && not (opaque target) ->
               [mount_output dir (spec other name ".cmx" cmx, impl)]
           | _ -> [])
      | None, Some linked ->
          List.filter_map (fun ({slot; spec; relation; _} : Rule.dependency) ->
              if uses_cmx name && spec.kind = cmx && relation = Rule.Direct then
                Some (Rule.mount_directory slot, Rule.Dependency slot)
              else None) linked.artifacts
      | None, None -> [] in
    let names = Set.elements (Map.find path imported) in
    (* A signature can refer to a sibling unit of its producer, or to an
       inherited interface. The report does not describe that external type
       closure. Expose linked interfaces when compiling against it, but do
       not make inherited modules directly nameable or inline their CMXs. *)
    let linked_interfaces =
      if List.exists (fun name -> Map.mem name env.linked) names then
        List.filter_map (fun (dep : Rule.dependency) ->
            if is_cmi dep.spec then Some (Rule.mount_directory dep.slot, dependency_mount dep) else None)
          dependencies
      else [] in
    let mounts = List.concat_map dependency names @ linked_interfaces in
    let dirs = List.map fst mounts @ List.filter_map (stdlib_dir env) names |> List.sort_uniq String.compare in
    let includes = List.concat_map (fun dir -> [literal "-I"; literal dir]) dirs in
    (* With an explicit interface, the neighbouring compiled CMI is also
       the compiler's interface-presence marker. Never mount the .mli text. *)
    let intf_suffix =
      if Option.is_some (own_interface unit path) then ["-intf-suffix"; ".cmi"] else [] in
    let primary = if is_impl then ".cmx" else ".cmi" in
    let argv = List.map literal (["-c"] @ (if is_impl then ["-S"] else []) @ get target flags @ intf_suffix) @
               includes @ [literal "-o"; [Action.Output_name (Filename.basename unit.stem ^ primary)];
                           [Action.Input_path (mount path)]] in
    {id = Map.find path ids; trace_name = (if is_impl then "ocaml-ml" else "ocaml-mli");
     source_paths = [path]; consumed = List.map snd mounts;
     operation = operation Launcher argv "." "stdout" "stderr" (produces (Map.find path by_source))} in
  let stubs, stub_inputs = stub_actions target (List.assoc "stubs" sources) dependencies in
  let stub_argv, stub_mounts = List.split stub_inputs in
  let compilation = List.map action schedule @ stubs in
  let native_members = implementation_order env.units references in
  let native_argv, native_mounts = List.map (fun path ->
      let role, unit = Map.find path owners in
      let member ext =
        let name = Filename.basename unit.stem ^ ext in
        let mount = "work/_units" / role / name in
        mount, Rule.Produced (mount, (Map.find path ids, name)) in
      let cmx, cmx_mount = member ".cmx" and _, obj_mount = member ".o" in
      [Action.Input_path cmx], [cmx_mount; obj_mount]) native_members |> List.split in
  let make id trace_name argv consumed outputs : Rule.action =
    {id; trace_name; source_paths = []; consumed;
     operation = operation Launcher argv "." "stdout" "stderr" (produces outputs)} in
  let append tail finish = Rule.Emit (compilation @ tail, Rule.Finish finish) in
  match kind target with
  | Library ->
      let archive_outputs = archives target in
      let stem = get target archive in
      let archive = make "archive" "ocaml-archive"
          ([literal "-a"; literal "-o"; output_name (stem ^ ".cmxa")] @ native_argv)
          (List.concat native_mounts @ stub_mounts) archive_outputs in
      let archive = if stub_argv = [] then archive else
          let append : Action.step =
            {program = Launcher; argv = [literal "--hlab-ar"; literal "r"; output_name (stem ^ ".a")] @ stub_argv;
             cwd = "."; stdin = Null; stdout = "ar-stdout"; stderr = "ar-stderr"} in
          {archive with operation = {archive.operation with steps = archive.operation.steps @ [append]}} in
      let finish = List.map (fun (spec : Artifact.spec) ->
          let id = match List.find_opt (fun ((unit : Artifact.spec), _) -> unit.name = spec.name) outputs with
            | Some (_, path) -> Map.find path ids
            | None -> archive.id in
          Rule.Output (id, spec.name)) exports in
      append [archive] finish
  | Binary | Test as kind ->
      (* OCaml libraries have a positional CMXA and a sibling archive that
         ocamlopt opens itself. C ABI archives are positional as well.
         Preserve the declared order; inherited interfaces do not imply
         a native archive position. *)
      let external_argv, external_mounts = List.filter_map (fun ({slot; spec; relation; _} as dep : Rule.dependency) ->
          if relation <> Rule.Direct then None
          else if spec.kind = cmxa then
            let companion = List.find (fun (other : Rule.dependency) ->
                other.spec.kind = native_archive && archive_key other = archive_key dep) dependencies in
            Some ([Action.Input_path (Rule.mount_path slot)], [dependency_mount dep; dependency_mount companion])
          else if C_abi.is_archive spec then Some ([Action.Input_path (Rule.mount_path slot)], [dependency_mount dep])
          else None) dependencies |> List.split in
      let stdlib = List.concat_map (fun name -> [literal "-I"; literal ("+" ^ name); literal (name ^ ".cmxa")])
          (get target stdlib_libraries) in
      let c_flags = List.concat_map (fun flag -> [literal "-cclib"; literal flag]) (get target c_link_flags) in
      let wraps = if kind = Test then
          List.concat_map (fun symbol -> [literal "-ccopt"; literal ("-Wl,--wrap=" ^ symbol)])
            (get target wrap_symbols)
        else [] in
      let exe = executable target in
      let prefix, link_outputs =
        if relocatable target then
          ([literal "--hlab-link-distribution"; output_name exe.name; literal (launcher_script exe.name)] @
           List.map output_name [real_name exe.name; loader; libc; libm] @
           List.map literal ["-ccopt"; "-Wl,--no-dynamic-linker"; "-ccopt"; "-s"], exports)
        else ([literal "-ccopt"; literal "-s"; literal "-o"; output_name exe.name], [exe]) in
      let link = make "link" "ocaml-link"
          (prefix @ stdlib @ stub_argv @ external_argv @ native_argv @ c_flags @ wraps)
          (List.concat external_mounts @ List.concat native_mounts @ stub_mounts) link_outputs in
      if kind = Binary then
        append [link] (List.map (fun (spec : Artifact.spec) -> Rule.Output (link.id, spec.name)) exports)
      else
        let logs = logs () in
        let outputs = List.map (fun (spec : Artifact.spec) ->
            spec, if spec.name = "stdout" then Action.Stdout 0 else Action.Stderr 0) logs in
        let run : Rule.action =
          {id = "run"; trace_name = "test-run"; source_paths = List.assoc "run" sources;
           consumed = [Rule.Produced ("test", (link.id, exe.name))];
           operation = operation (Mounted "test") [] "work" "out/stdout" "out/stderr" outputs} in
        let streams = List.map (fun (spec : Artifact.spec) -> Rule.Output (run.id, spec.name)) logs in
        append [link; run] (streams @ (if restorable target then [Rule.Output (link.id, exe.name)] else []))

let recipe target ~platform:_ ~libraries ~sources ~dependencies ~exports =
  let paths = List.assoc "compile" sources in
  let spec : Artifact.spec =
    {name = "modules.dep"; kind = Specific ("ocaml", "dependency-report");
     role = "modules"; abi = None; executable = false; requirements = []} in
  let argv = [[Action.Literal "-depend"]; [Action.Literal "-modules"]] @
             List.map (fun path -> [Action.Input_path (mount path)]) paths in
  let step : Action.step =
    {program = Launcher; argv; cwd = "."; stdin = Null; stdout = "out/modules.dep"; stderr = "stderr"} in
  let action : Rule.action =
    {id = "discover"; trace_name = "ocaml-depend"; source_paths = paths; consumed = [];
     operation = {steps = [step]; outputs = [spec, Action.Stdout 0]}} in
  let expand report = checked (fun () -> compile target ~libraries ~sources ~dependencies ~exports report) in
  Rule.Discover (action, spec.name, expand)

let backend : Rule.t =
  {implementation = "ocaml 2"; schemas; toolchain = Some "ocaml"; select; exports; forward; check; recipe}
