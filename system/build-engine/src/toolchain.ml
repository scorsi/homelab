open Common
module Catalog = Toolchain_catalog

type measured = {
  target : string;
  identity : Blake3_digest.t;
  launcher : string;
  runner : Cas_ref.blob;
  libraries : Set.t Map.t;
  remeasure : unit -> Blake3_digest.t;
}
let io fn =
  try fn () with
  | Unix.Unix_error (code, _, p) -> fail "toolchain" "%s: %s" p (Unix.error_message code)
  | Sys_error msg | Store.Error (_, msg) -> fail "toolchain" "%s" msg


(* The catalog is read as a build file is: at most the memory limit and one byte, under a budget
   of its own with the limits of the configuration. [after_read] is given its path and the bytes
   read, which are the bytes parsed. *)
let catalog ~(watch : Watch.precise) ~(limits : Build_index.limits) ~after_read workspace =
  let file = workspace / Catalog.filename in
  io (fun () ->
      if (watch.entry file).st_kind <> Unix.S_REG then fail "toolchain" "%s: expected a regular file" file;
      let budget = Sexp_budget.start ~now:Platform.monotonic_time ~time_ms:limits.time_ms
          ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
      match Build_index.read_file limits file with
      | Ok text -> after_read file text; Catalog.parse budget ~file text
      | Error Build_index.Too_long -> Catalog.exceeded file Sexp_budget.Memory
      | Error (Build_index.System message) -> fail "toolchain" "%s: %s" file message)

let cover (watch : Watch.precise) workspace root (closure : Catalog.closure) =
  Set.iter (fun relative ->
      let full = root / relative in
      if (watch.entry full).st_kind <> Unix.S_REG then
        fail "toolchain" "%s: expected a regular glue file" full) closure.members;
  let pin path =
    if (watch.entry path).st_kind <> Unix.S_REG then fail "toolchain" "%s: expected a regular pin file" path
  in
  Map.iter (fun source snapshot -> pin (workspace / source); pin (root / snapshot)) closure.pins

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

let encode name root (tool : Catalog.toolchain) pins members =
  let open Formats.Write in
  let b = Buffer.create 4096 in
  bytes b "homelab-build-toolchain-identity\000";
  bytes b "HBLD\005\003";
  List.iter (sized b) [name; tool.host; tool.target; tool.launcher];
  (match tool.location with Catalog.Bound -> u8 b 1; sized b root | Relocatable -> u8 b 2);
  list b (fun b (path, installed, basename, digest) ->
      List.iter (sized b) [path; installed; basename];
      bytes b digest) pins;
  list b (fun b (path, (mode, reference)) ->
      sized b path;
      u32 b mode;
      bytes b (Cas_ref.wire reference)) members;
  list b (fun b (name, modules) ->
      sized b name;
      list b sized (Set.elements modules)) (Map.bindings tool.libraries);
  Store.blake3 (Buffer.contents b)

let measure_covered ~pin_error workspace name root (tool : Catalog.toolchain) =
  let launcher = root / tool.launcher in
  if not (Set.mem tool.launcher tool.closure.members) then
    fail "toolchain" "%s: launcher must be a declared glue file" launcher;
  let pins = pins ~pin_error workspace root tool.closure.pins in
  let members = Set.elements tool.closure.members |> List.map (fun relative ->
      let path = root / relative in
      let st = Unix.lstat path in
      if st.st_kind <> Unix.S_REG then fail "inputs-changed" "%s changed during measurement" path;
      let mode = st.st_perm land 0o777 in
      if relative = tool.launcher then begin
        if mode land 0o111 = 0 then fail "toolchain" "%s: launcher is not executable" launcher;
        (try Unix.access launcher [Unix.X_OK] with
         | Unix.Unix_error _ -> fail "toolchain" "%s: launcher is not executable" launcher)
      end;
      relative, (mode, Store.hash_file path)) in
  let _, runner = List.assoc tool.launcher members in
  encode name root tool pins members, runner

let measure ~watch ~workspace ~roots ~catalog requests =
  io (fun () ->
      let host = Platform.linux_host () in
      (* Cover the glue and pins of every selected toolchain before hashing,
         including files shared by two catalog entries. The watch remains live after
         the measured identities have been returned to the planner. *)
      let selected = List.fold_left (fun selected name ->
          let tool = match Map.find_opt name catalog with
            | Some tool -> tool
            | None -> fail "toolchain" "%s: unknown toolchain %s" Catalog.filename name in
          if tool.Catalog.host <> host then
            fail "toolchain" "%s: host %s does not match %s" name tool.host host;
          if Map.mem name selected then selected
          else begin
            let root = match Map.find_opt name roots with
              | Some p -> Unix.realpath p
              | None -> fail "toolchain" "%s: missing toolchain-root configuration" name in
            if (watch.Watch.entry root).st_kind <> Unix.S_DIR then fail "toolchain" "%s: root is not a directory" root;
            cover watch workspace root tool.closure;
            Map.add name (root, tool) selected
          end) Map.empty requests in
      watch.check ();
      let measured = Map.mapi (fun name (root, (tool : Catalog.toolchain)) ->
          let identity, runner = measure_covered ~pin_error:"toolchain" workspace name root tool in
          let remeasure () =
            io (fun () -> fst (measure_covered ~pin_error:"inputs-changed" workspace name root tool))
          in
          {target = tool.target; identity; launcher = root / tool.launcher; runner;
           libraries = tool.libraries; remeasure}) selected in
      watch.check ();
      measured)

let validate name tool =
  if tool.remeasure () <> tool.identity then
    fail "inputs-changed" "toolchain %s changed during execution" name
