type file = string * bool * Cas_ref.blob

type program = Launcher | Produced of string | Mounted of string
type atom = Literal of string | Input_path of string | Output_name of string
type stdin = Null | From_file of string

type step = {
  program : program;
  argv : atom list list;
  cwd : string;
  stdin : stdin;
  stdout : string;
  stderr : string;
}
(** Paths are relative to the action directory; [cwd] may also be ["."]. Each
    argument concatenates its atoms, resolving placeholders relative to [cwd]. *)

type output_source = File of string | Stdout of int | Stderr of int
(** Stream sources refer to a zero-based step index. *)

type operation = {
  steps : step list;
  outputs : (Artifact.spec * output_source) list;
}
(** The runtime requirements of an output's specification are no part of the
    closed operation: {!make} does not read them and {!encode} does not write
    them. *)

type t = private {
  toolchain : string;
  identity : Blake3_digest.t;
  runner : Cas_ref.blob;
  platform : string;
  scratch_root : string;
  operation : operation;
  inputs : file list;
  consumed : file list;
  environment : (string * string) list;
}

(** Validate the closed operation and sort its unordered sets. *)
val make :
  toolchain:string -> identity:Blake3_digest.t -> runner:Cas_ref.blob ->
  platform:string -> scratch_root:string -> environment:(string * string) list ->
  inputs:file list -> consumed:file list -> operation -> t

(** The canonical bytes of [docs/formats.md], "Action". Two actions that differ
    only in the runtime requirements of their outputs have the same bytes,
    hence the same key. *)
val encode : t -> string
val key : string -> Action_key.t
val specs : t -> Artifact.spec list
val output_path : operation -> output_source -> string
val argv : t -> step -> string list
val relative_to : cwd:string -> string -> string
val artifact_file : string * Artifact.t -> file

(** Run [fn] and report a {!Store.Error} as a diagnostic: category [store-corrupt] for
    {!Store.err_corrupt}, [execution] for every other code. A caller that must tell the other
    codes apart, {!Store.err_missing} among them, handles {!Store.Error} itself. *)
val store_call : (unit -> 'a) -> 'a
