open Declaration

let visibility = field "visibility" Visibility
let toolchain = field "toolchain" (Symbol Token)
let platform = field "platform" (Text Token)
let edition = field "edition" (Text (Enum ["2015"; "2018"; "2021"; "2024"]))
let optimize = field "optimize" (Text (Enum ["0"; "1"; "2"; "3"; "s"; "z"]))
let crate =
  let first = "abcdefghijklmnopqrstuvwxyz_" in
  field "crate" (Text (Identifier {first; rest = first ^ "0123456789"; max_length = 64}))
let flags = field "flags" (Texts (Enum [
    "-Cdebuginfo=0"; "-Cdebuginfo=1"; "-Cdebuginfo=2";
    "-Cpanic=abort"; "-Cpanic=unwind";
    "-Cdebug-assertions=on"; "-Cdebug-assertions=off";
    "-Coverflow-checks=on"; "-Coverflow-checks=off";
    "-Crelocation-model=pic"; "-Ccodegen-units=1";
  ], Sequence {unique = true}))
let root = field "root" (Text Relative)
let srcs = field "srcs" Sources
let links = field "links" (Dependencies Set)
let output = field "output" (Text Leaf)

let bindings =
  ["rust-library", Rule.Library; "rust-staticlib", Rule.Staticlib;
   "rust-binary", Rule.Binary; "rust-test", Rule.Test]

let registry =
  let fields = [Field visibility; Field toolchain; Field platform; Field edition; Field optimize;
                Field crate; Field flags; Field root; Field srcs; Field links] in
  let schemas = List.map (fun (rule, kind) ->
      schema ~rule (if kind = Rule.Binary then Field output :: fields else fields)) bindings in
  match registry schemas with Ok registry -> registry | Error message -> invalid_arg message

(* Transitional input to the existing Rust graph, action v1 and executor.
   The backend contract will replace this record; do not extend the codec for it. *)
type transitional_target = {
  rule : Rule.t;
  toolchain : string;
  platform : string;
  edition : string;
  optimize : string;
  crate : string;
  flags : string list;
  root : string;
  srcs : source list;
  links : target_ref list;
  outputs : string list;
}

let lower_transitional target =
  let get f = Option.get (get target f) in
  let rule = List.assoc (rule target) bindings in
  let crate = get crate in
  let binary = if rule = Rule.Binary then Some (get output) else None in
  {rule; toolchain = get toolchain; platform = get platform; edition = get edition;
   optimize = get optimize; crate; flags = get flags; root = get root;
   srcs = get srcs; links = get links; outputs = Rule.outputs rule ~crate ~binary}
