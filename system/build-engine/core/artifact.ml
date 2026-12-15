type kind = Executable | Static_archive | Log | Specific of string * string

let c_header = Specific ("c", "header")
let c_object = Specific ("c", "object")

type spec = {
  name : string;
  kind : kind;
  role : string;
  abi : string option;
  executable : bool;
}

type origin = { producer : string; output : spec }

type t = { spec : spec; reference : Cas_ref.blob }

let bind spec reference = {spec; reference}
let bind_recorded spec ~executable reference = bind {spec with executable} reference
let spec artifact = artifact.spec
let reference artifact = artifact.reference
