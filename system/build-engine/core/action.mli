type file = string * bool * Cas_ref.blob

type program =
  | Launcher
  (** The verified launcher; its configured path is also argv[0]. *)
  | Produced of {path : string; argv0 : string}
  (** A regular file created by an earlier step, relative to the action directory,
      with the exact spelling to pass as argv[0]. *)

type stdin = Null | From_file of string

type step = {
  program : program;
  argv : string list;
  (** Arguments after argv[0], in order. *)
  cwd : string;
  stdin : stdin;
  stdout : string;
  stderr : string;
}
(** Paths are relative to the action directory; [cwd] may also be ["."]
    and [Null] reads from /dev/null. Capture files must not already exist. *)

type operation = {
  canonical : string;
  trace_name : string;
  steps : step list;
  outputs : (Artifact.spec * string) list;
}
(** The backend supplies both the canonical bytes and the corresponding ordered
    steps. Outputs pair promised specs, in export order, with paths relative
    to the action directory. They are collected only after all steps succeed. *)

type t = {
  operation : operation;
  runner : Cas_ref.blob;
  inputs : file list;
  consumed : file list;
  environment : (string * string) list;
}

val encode : t -> string
val key : string -> Action_key.t
val output_names : t -> string list
val artifact_file : string * Artifact.t -> file
