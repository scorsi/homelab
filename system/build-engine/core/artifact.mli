type kind = Executable | Static_archive | Log | Specific of string * string

(** The backend's promise. [name] is a file name; [role] describes how the
    artifact is consumed (for example, as a named library). *)
type spec = {
  name : string;
  kind : kind;
  role : string;
  abi : string option;
  executable : bool;
}

(** A graph reference identifies a promised output before its blob is known. *)
type origin = { producer : string; output : spec }

val compare_origin : origin -> origin -> int
val mount_path : inherited:bool -> origin -> string
val inherited_path : string -> bool

type t

val bind : spec -> Cas_ref.blob -> t

(** Bind an index, execution or plan record after matching its name. V1 uses
    the recorded mode for materialization and keying, not the promised mode. *)
val bind_recorded : spec -> executable:bool -> Cas_ref.blob -> t
val spec : t -> spec
val reference : t -> Cas_ref.blob
