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

type t

val bind : spec -> Cas_ref.blob -> t
val spec : t -> spec
val reference : t -> Cas_ref.blob
