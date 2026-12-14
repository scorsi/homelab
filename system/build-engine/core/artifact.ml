type kind = Executable | Static_archive | Log | Specific of string * string

type spec = {
  name : string;
  kind : kind;
  role : string;
  abi : string option;
  executable : bool;
}

type origin = { producer : string; output : spec }

let compare_origin a b =
  let c = String.compare a.producer b.producer in
  if c = 0 then String.compare a.output.name b.output.name else c

let inherited_prefix = "_outputs/_transitive/"

let mount_path ~inherited {producer; output} =
  let project, target = Common.split_label producer in
  let prefix = if inherited then inherited_prefix else "_outputs/" in
  prefix ^ project ^ "/" ^ target ^ "/" ^ output.name

let inherited_path = String.starts_with ~prefix:inherited_prefix

type t = { spec : spec; reference : Cas_ref.blob }

let bind spec reference = {spec; reference}
let bind_recorded spec ~executable reference = bind {spec with executable} reference
let spec artifact = artifact.spec
let reference artifact = artifact.reference
