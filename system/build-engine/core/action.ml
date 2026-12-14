open Common

type file = string * bool * Cas_ref.blob
type t = {
  target : Formats.target;
  identity : string;
  runner : Cas_ref.blob;
  inputs : file list;
  consumed : file list;
  environment : (string * string) list;
}

let encode a =
  let open Formats.Write in
  let t = a.target and b = Buffer.create 512 in
  let pair b (k, v) = sized b k; sized b v in
  header b 3;
  u8 b (Rule.tag t.rule);
  sized b t.toolchain;
  sized b a.identity;
  bytes b (Cas_ref.wire a.runner);
  sized b t.platform;
  sized b t.edition;
  sized b t.optimize;
  sized b t.crate;
  list b sized t.flags;
  sized b t.root;
  list b Formats.write_file a.inputs;
  list b Formats.write_file a.consumed;
  list b pair a.environment;
  list b sized t.outputs;
  sized b "local";
  Buffer.contents b

let key bytes = Store.blake3 ("homelab-build-engine-action-key\000" ^ bytes)

let consumed dependencies outputs =
  let files = List.concat_map (fun label ->
      let project, target = split_label label in
      List.map (fun (name, mode, r) ->
          "_outputs" / project / target / name, mode, r) (Map.find label outputs)) dependencies in
  List.sort (fun (a, _, _) (b, _, _) -> String.compare a b) files

let prepare (cfg : Config.config) reference (node : Graph.node) outputs =
  let tool = Map.find node.decl.toolchain cfg.tools in
  let inputs = Inputs.references reference node.inputs in
  let action = {
    target = node.decl;
    identity = tool.identity;
    runner = Graph.hash tool.launcher;
    inputs;
    consumed = consumed node.deps outputs;
    environment = Map.bindings cfg.environment;
  } in
  tool.launcher, action

let command a = Rule.command a.target.rule

let link_arguments consumed =
  let externs, archives = List.partition_map (fun (path, _, _) ->
      let file = Filename.basename path in
      if String.starts_with ~prefix:"lib" file && Filename.check_suffix file ".rlib" then
        let crate = String.sub file 3 (String.length file - 3 - String.length ".rlib") in
        Either.Left ["--extern"; crate ^ "=" ^ path]
      else if String.starts_with ~prefix:"lib" file && Filename.check_suffix file ".a" then
        Either.Right ("-Clink-arg=" ^ path)
      else invalid_arg ("unexpected Rust dependency artifact: " ^ path)) consumed in
  List.concat externs @ archives

let arguments a launcher =
  let t = a.target in
  let kind, output =
    match t.rule with
    | Rule.Test -> "--test", "../test"
    | rule -> "--crate-type=" ^ Rule.command rule, "../out/" ^ List.hd t.outputs
  in
  let settings = [launcher; "--edition=" ^ t.edition; "--crate-name=" ^ t.crate; kind;
                  "--target=" ^ t.platform; "-Copt-level=" ^ t.optimize] in
  Array.of_list (settings @ t.flags @ link_arguments a.consumed @ [t.root; "-o"; output])
