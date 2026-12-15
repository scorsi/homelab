open Common
module Catalog = Toolchain_catalog

type measured = {
  identity : Blake3_digest.t;
  launcher : string;
  runner : Cas_ref.blob;
  remeasure : unit -> Blake3_digest.t;
}
type member = Regular of int * Cas_ref.blob | Directory of int | Symlink of string

let io fn =
  try fn () with
  | Unix.Unix_error (code, _, p) -> fail "toolchain" "%s: %s" p (Unix.error_message code)
  | Sys_error msg | Store.Error (_, msg) -> fail "toolchain" "%s" msg

let regular (watch : Watch.precise) file fn =
  if (watch.entry file).st_kind <> Unix.S_REG then fail "toolchain" "%s: expected a regular file" file;
  let fd = Platform.open_regular file in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> fn fd)

let catalog ~watch workspace =
  let file = workspace / Catalog.filename in
  io (fun () -> regular watch file (fun fd -> Catalog.parse ~file ~read:(Unix.read fd)))

let cover (watch : Watch.precise) workspace root (closure : Catalog.closure) =
  let members = ref Map.empty in
  let rec add tree relative kind =
    let full = root / relative in
    let mismatch () = fail "toolchain" "%s: expected %s" full
        (if tree then "a directory for a tree member" else "a regular file or symlink") in
    if Map.mem relative !members then fail "toolchain" "%s: overlapping closure member" full;
    members := Map.add relative kind !members;
    match kind with
    | Unix.S_DIR when tree ->
        watch.tree_directory full;
        Array.iter (fun name ->
            let child = relative / name in
            (* Recurse only into directories. Never follow links while walking a tree. *)
            let kind = (watch.entry (root / child)).st_kind in
            add (kind = Unix.S_DIR) child kind) (Sys.readdir full)
    | Unix.S_REG | Unix.S_LNK when not tree -> ()
    | Unix.S_DIR | Unix.S_REG | Unix.S_LNK -> mismatch ()
    | _ -> fail "toolchain" "%s: special files are not allowed in a closure" full
  in
  Map.iter (fun relative kind ->
      add (kind = Catalog.Tree) relative (watch.entry (root / relative)).st_kind) closure.members;
  let pin path =
    if (watch.entry path).st_kind <> Unix.S_REG then fail "toolchain" "%s: expected a regular pin file" path
  in
  Map.iter (fun source snapshot -> pin (workspace / source); pin (root / snapshot)) closure.pins;
  !members

let pin_bytes ~pin_error file =
  let fd = Platform.open_regular file in
  let max = 64 + 2 + 255 + 1 in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      let bytes = Bytes.create (max + 1) in
      let rec read offset =
        if offset > max then fail pin_error "%s: invalid pin manifest length" file;
        match Unix.read fd bytes offset (Bytes.length bytes - offset) with
        | 0 -> Bytes.sub_string bytes 0 offset
        | n -> read (offset + n)
      in read 0)

let pins ~pin_error workspace root pins =
  Map.bindings pins |> List.map (fun (source, snapshot) ->
      let manifest = workspace / source in
      let bytes = pin_bytes ~pin_error manifest in
      let bad () = fail pin_error "%s: invalid SHA-256 pin manifest" manifest in
      let digest, basename =
        match String.split_on_char '\n' bytes with
        | [line; ""] when String.length line > 66 && String.sub line 64 2 = "  " ->
            let basename = String.sub line 66 (String.length line - 66) in
            if not (Lexical.leaf basename) ||
               String.exists (function ' ' | '\t' | '\r' | '\\' -> true | _ -> false) basename then bad ();
            let digest = try unhex (String.sub line 0 64) with Exit -> bad () in
            digest, basename
        | _ -> bad ()
      in
      let installed = root / snapshot in
      if pin_bytes ~pin_error installed <> bytes then
        fail pin_error "%s: pin snapshot mismatch against %s" installed manifest;
      source, snapshot, basename, digest)

let verify_symlinks root location members =
  let rec add_ancestors acc p =
    let parent = Filename.dirname p in
    if parent = "." || Set.mem parent acc then acc
    else add_ancestors (Set.add parent acc) parent
  in
  let ancestors = Map.fold (fun p _ acc -> add_ancestors acc p) members Set.empty in
  let check link raw =
    let bad () = fail "toolchain" "%s: symlink does not resolve inside the closure: %s" (root / link) raw in
    let expand parent target =
      if absolute target then
        let prefix = if root = "/" then "/" else root ^ "/" in
        if location = Catalog.Bound && String.starts_with ~prefix target then
          [], components (String.sub target (String.length prefix) (String.length target - String.length prefix))
        else bad ()
      else parent, components target
    in
    let here parent = String.concat "/" (List.rev parent) in
    let rec resolve fuel parent = function
      | [] -> if not (Map.mem (here parent) members) then bad ()
      | ("" | ".") :: rest -> resolve fuel parent rest
      | ".." :: rest -> (match parent with [] -> bad () | _ :: parent -> resolve fuel parent rest)
      | item :: rest ->
          let full = path (here parent) item in
          match Map.find_opt full members with
          | Some (Symlink target) when fuel > 0 ->
              let parent, target = expand parent target in
              resolve (fuel - 1) parent (target @ rest)
          | Some (Directory _) -> resolve fuel (item :: parent) rest
          | Some (Regular _) when rest = [] -> ()
          | None when Set.mem full ancestors -> resolve fuel (item :: parent) rest
          | _ -> bad ()
    in
    let parent = List.tl (List.rev (components link)) in
    let parent, target = expand parent raw in
    resolve 39 parent target (* Linux permits at most 40 symlink expansions. *)
  in
  Map.iter (fun path -> function Symlink raw -> check path raw | _ -> ()) members

let encode name root (tool : Catalog.toolchain) pins members =
  let open Formats.Write in
  let b = Buffer.create 4096 in
  bytes b "homelab-build-toolchain-identity\000";
  header b 5;
  List.iter (sized b) [name; tool.host; tool.target; tool.launcher];
  (match tool.location with Catalog.Bound -> u8 b 1; sized b root | Relocatable -> u8 b 2);
  list b (fun b (path, installed, basename, digest) ->
      List.iter (sized b) [path; installed; basename];
      bytes b digest) pins;
  list b (fun b (path, kind) ->
      sized b path;
      match kind with
      | Regular (mode, reference) -> u8 b 1; u32 b mode; bytes b (Cas_ref.wire reference)
      | Directory mode -> u8 b 2; u32 b mode
      | Symlink target -> u8 b 3; sized b target) (Map.bindings members);
  Store.blake3 (Buffer.contents b)

let measure_covered ~pin_error workspace name root (tool : Catalog.toolchain) covered =
  let launcher = root / tool.launcher in
  (match Map.find_opt tool.launcher covered with
   | Some Unix.S_REG when (Unix.lstat launcher).st_perm land 0o111 <> 0 ->
       (try Unix.access launcher [Unix.X_OK] with
        | Unix.Unix_error _ -> fail "toolchain" "%s: launcher is not executable" launcher)
   | _ -> fail "toolchain" "%s: launcher must be an executable regular closure member" launcher);
  let pins = pins ~pin_error workspace root tool.closure.pins in
  let members = Map.mapi (fun relative expected ->
      let path = root / relative in
      let st = Unix.lstat path in
      if st.st_kind <> expected then fail "inputs-changed" "%s changed during measurement" path;
      let mode = st.st_perm land 0o777 in
      match expected with
      | Unix.S_REG -> Regular (mode, Store.hash_file path)
      | Unix.S_DIR -> Directory mode
      | Unix.S_LNK -> Symlink (Unix.readlink path)
      | _ -> assert false) covered in
  verify_symlinks root tool.location members;
  let runner = match Map.find tool.launcher members with
    | Regular (_, runner) -> runner | _ -> assert false in
  encode name root tool pins members, runner

let measure ~watch ~workspace ~roots ~catalog requests =
  io (fun () ->
      let host = Platform.linux_host () in
      (* Cover every selected closure before hashing any of them, including
         files shared by two catalog entries. The watch remains live after
         the measured identities have been returned to the planner. *)
      let selected = List.fold_left (fun selected (name, target) ->
          let tool = match Map.find_opt name catalog with
            | Some tool -> tool
            | None -> fail "toolchain" "%s: unknown toolchain %s" Catalog.filename name in
          if tool.Catalog.host <> host then
            fail "toolchain" "%s: host %s does not match %s" name tool.host host;
          if tool.target <> target then
            fail "toolchain" "%s: target %s does not match requested platform %s" name tool.target target;
          if Map.mem name selected then selected
          else begin
            let root = match Map.find_opt name roots with
              | Some p -> Unix.realpath p
              | None -> fail "toolchain" "%s: missing toolchain-root configuration" name in
            if (watch.Watch.entry root).st_kind <> Unix.S_DIR then fail "toolchain" "%s: root is not a directory" root;
            Map.add name (root, tool, cover watch workspace root tool.closure) selected
          end) Map.empty requests in
      watch.check ();
      let measured = Map.mapi (fun name (root, (tool : Catalog.toolchain), covered) ->
          let identity, runner = measure_covered ~pin_error:"toolchain" workspace name root tool covered in
          let remeasure () =
            io (fun () ->
                let covered = cover watch workspace root tool.closure in
                fst (measure_covered ~pin_error:"inputs-changed" workspace name root tool covered))
          in
          {identity; launcher = root / tool.launcher; runner; remeasure}) selected in
      watch.check ();
      measured)

let validate name tool =
  if tool.remeasure () <> tool.identity then
    fail "inputs-changed" "toolchain %s changed during execution" name
