type visibility = Public | Product | Project
type source = Path of string | Glob of string
type target_ref = Local of string | Qualified of string * string
type order = Set | Sequence of { unique : bool }
type identifier = { first : string; rest : string; max_length : int }
type text =
  | Token | Relative | Leaf | Enum of string list
  | Identifier of identifier
  | Identifier_setting of { name : identifier; reserved : string list }
    (** An identifier, optionally followed by [="VALUE"]. The value is literal
        UTF-8 excluding NUL, CR, LF and double quote. *)

type _ sort =
  | Text : text -> string sort
  | Symbol : text -> string sort
  | Visibility : visibility sort
  | Sources : source list sort
  | Dependencies : order -> target_ref list sort
  | Texts : text * order -> string list sort

(** The common input of the language adapter and the wire decoder. Values
    outside the flat declaration vocabulary are represented as [Other];
    its boolean records whether such a value contains an opaque glob. *)
type scalar = Str of string | Atom of string | Pattern of string | Other of bool
type raw = Scalar of scalar | Items of scalar list

type 'a field
type packed = Field : 'a field -> packed
type schema
type registry
type t
type project = private {
  name : string;
  product : string;
  targets : t list;
  aliases : (string * string) list;
}

type category =
  | Unknown_rule | Invalid_name | Missing_field | Unknown_field | Duplicate_field
  | Wrong_type | Invalid_value | Duplicate_item | Misplaced_glob
  | Malformed_wire | Non_canonical
type error = { category : category; field : string option; message : string }

val field : string -> 'a sort -> 'a field
(** Every target schema also requires the common [visibility] field. *)
val schema : rule:string -> packed list -> schema
val schema_rule : schema -> string
val registry : schema list -> (registry, string) result
val rules : registry -> string list
val validate :
  tick:(unit -> unit) -> registry -> rule:string -> name:string ->
  (string * raw) list -> (t, error) result
val rule : t -> string
val name : t -> string
val get : t -> 'a field -> 'a option
val visibility : t -> visibility
val equal : t -> t -> bool

val project :
  tick:(unit -> unit) -> name:string -> product:string -> aliases:(string * string) list ->
  t list -> (project, error) result
val encode_declaration : project -> string
val decode_declaration : registry -> string -> (project, error) result
val encode_bundle : (string * project) list -> (string, error) result
val decode_bundle : registry -> string -> ((string * project) list, error) result
