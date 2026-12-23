type visibility = Public | Product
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

(** A rule and its checked, normalized fields, without the name of a target. *)
type unnamed

type project = private {
  name : string;
  product : string;
  targets : t list;
  exports : (string * visibility) list;
}

type category =
  | Unknown_rule | Invalid_name | Missing_field | Unknown_field | Duplicate_field
  | Wrong_type | Invalid_value | Duplicate_item | Misplaced_glob
  | Unknown_target | Malformed_wire | Non_canonical
type error = { category : category; field : string option; message : string }

val field : string -> 'a sort -> 'a field
val schema : rule:string -> packed list -> schema
val schema_rule : schema -> string

(** The names of the fields, in bytewise order. *)
val schema_fields : schema -> string list

(** Refuses an invalid or repeated name of a rule or field, and a rule named [glob] or [target]:
    the native interface of build files has functions of these names. *)
val registry : schema list -> (registry, string) result
val rules : registry -> string list

(** The fields of a registered rule under their names, in bytewise order. Raises
    [Invalid_argument] for an unknown rule. *)
val rule_fields : registry -> string -> (string * packed) list

val sort : 'a field -> 'a sort

(** The one checker of declarations. It reports the first fault: the rule, the name, the unknown
    and duplicate fields in the order given, then for each field of the schema in bytewise order
    its absence, the type of its value, each item in order (type, then validity) and a duplicate
    item. *)
val validate :
  tick:(unit -> unit) -> registry -> rule:string -> name:string ->
  (string * raw) list -> (t, error) result

(** {!validate} for a declaration that gets its name later, by {!with_name}. *)
val validate_unnamed :
  tick:(unit -> unit) -> registry -> rule:string ->
  (string * raw) list -> (unnamed, error) result

(** Fails for an invalid target name only. *)
val with_name : unnamed -> string -> (t, error) result

val rule : t -> string
val name : t -> string
val get : t -> 'a field -> 'a option
val equal : t -> t -> bool

(** The normalized fields, sorted by name. *)
val declared_fields : t -> (string * raw) list
val unnamed_fields : unnamed -> (string * raw) list
(** The [list<field>] of a declaration set, in the order given. Refuses [Other]
    and invalid UTF-8, in a name as in a value. *)
val encode_fields : (string * raw) list -> (string, error) result
(** Read the value of one field, what follows its name in such a list, without a
    schema: check the layout, the tags and the UTF-8, not the order or the
    texts. [bytes n] takes the next [n] bytes of the input and may raise;
    [remaining ()] is how many it still has, at most. *)
val decode_value : bytes:(int -> string) -> remaining:(unit -> int) -> (raw, error) result

val project :
  tick:(unit -> unit) -> name:string -> product:string -> exports:(string * visibility) list ->
  t list -> (project, error) result
val encode_declaration : project -> string

(** A set or a bundle is refused at its first invalid element in the order of
    the bytes, before what follows it is read; an absent field and a repeated
    item of a sequence are found at the end of their target. *)
val decode_declaration : registry -> string -> (project, error) result
val encode_bundle : (string * project) list -> (string, error) result
val decode_bundle : registry -> string -> ((string * project) list, error) result
