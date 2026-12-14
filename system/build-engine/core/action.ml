type file = string * bool * Cas_ref.blob

type program = Launcher | Produced of {path : string; argv0 : string}
type stdin = Null | From_file of string

type step = {
  program : program;
  argv : string list;
  cwd : string;
  stdin : stdin;
  stdout : string;
  stderr : string;
}

type operation = {
  canonical : string;
  trace_name : string;
  steps : step list;
  outputs : (Artifact.spec * string) list;
}

type t = {
  operation : operation;
  runner : Cas_ref.blob;
  inputs : file list;
  consumed : file list;
  environment : (string * string) list;
}

let encode a = a.operation.canonical
let key = Action_key.of_canonical ~blake3:Store.blake3
let output_names a = List.map (fun ((spec : Artifact.spec), _) -> spec.name) a.operation.outputs

let artifact_file (path, artifact) =
  path, (Artifact.spec artifact).executable, Artifact.reference artifact
