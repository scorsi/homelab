type file = string * bool * Cas_ref.blob

type operation = {
  canonical : string;
  command : string;
  argv : string list;
  run_generated_program : bool;
}

type t = {
  operation : operation;
  runner : Cas_ref.blob;
  inputs : file list;
  consumed : file list;
  environment : (string * string) list;
  output_names : string list;
}

let encode a = a.operation.canonical
let key = Action_key.of_canonical ~blake3:Store.blake3

let artifact_file (path, artifact) =
  path, (Artifact.spec artifact).executable, Artifact.reference artifact
