type kind = Executable | Static_archive | Log | Specific of string * string

val c_header : kind
(** [Specific ("c", "header")], independent of the producing backend. *)

val c_object : kind
(** [Specific ("c", "object")], a native object with the C ABI. *)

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

type t

val bind : spec -> Cas_ref.blob -> t

(** Bind an index, execution or plan record after matching its name. V1 uses
    the recorded mode for materialization and keying, not the promised mode. *)
val bind_recorded : spec -> executable:bool -> Cas_ref.blob -> t
val spec : t -> spec
val reference : t -> Cas_ref.blob
