(** Normalized package declarations ([docs/package-files.md], "Normalized declarations") and
    the one checker of their fields.

    A declaration is what a package file declares for one package, once checked and normalized.
    It holds nothing of the text that declared it: two files that normalize alike declare equal
    packages. Declarations have no encoded form and are compared as values. *)

(** {1 Syntax of names} *)

(** [[a-z][a-z0-9-]{0,63}]: a project, a product, a target or a package. *)
val name : string -> bool

(** [PROJECT:NAME], two names: the project and the target or package, when the text is one. *)
val label : string -> (string * string) option

(** 1 to 255 bytes of valid UTF-8, without NUL and without [/], and neither [.] nor [..]. *)
val entry_name : string -> bool

(** One or more entry names joined by [/], at most 4,095 bytes. *)
val tree_path : string -> bool

(** The last entry name of a tree path. *)
val leaf : string -> string

(** [sibling path name] is the tree path that has the directory of [path] and the leaf [name]:
    [name] itself when [path] has no [/]. *)
val sibling : string -> string -> string

(** One byte or more among the ASCII letters, the digits, [_], [-] and [.]: what a toolchain may
    declare as its [target]. *)
val platform_token : string -> bool

(** A platform token of at most 64 bytes: what a candidate may be asked for. *)
val platform : string -> bool

(** 1 to 255 bytes, each from [0x21] to [0x7e]. *)
val revision : string -> bool

(** A name that starts with [hlab-] and is longer than that prefix. *)
val built_command_name : string -> bool

(** The prefix [hlab-] of the commands of built packages. *)
val command_prefix : string

(** The rank of a layer, from [foundation], the lowest, to [applications]; none for another
    text. *)
val layer_rank : string -> int option

(** {1 Declarations} *)

type visibility = Product | Public

(** Which exports of a target a placement selects: every one, or those of these output names,
    sorted bytewise and distinct. *)
type outputs = All | Named of string list

(** Exports of one build target in one directory of the package tree.

    - [target] is the full label [PROJECT:TARGET].
    - [directory] is ["."] for the root of the tree, or a tree path. *)
type placement = { target : string; outputs : outputs; directory : string }

(** A built package, normalized.

    - [build] is sorted by target, then directory, then outputs, bytewise, [All] before
      [Named], and holds no two equal placements.
    - [commands] are command names of a built package, sorted bytewise and distinct.
    - [requires] are full labels [PROJECT:PACKAGE], sorted bytewise and distinct. *)
type t = private {
  name : string;
  build : placement list;
  commands : string list;
  requires : string list;
}

(** What a package file writes for a placement, before it is checked: the target as written,
    [TARGET] for a target of the file's own project or [PROJECT:TARGET]; the output names as
    written, [None] for [:all]; the directory as written. *)
type written = {
  written_target : string;
  written_outputs : string list option;
  written_directory : string;
}

(** [make ~project ~name ~build ~commands ~requires] checks and normalizes the fields of the
    package [name] of the package file of [project].

    [build] holds the placements in the order written; [commands] the names in the order
    written; [requires] the full labels, in the order written, a package of the same file being
    given as [project ^ ":" ^ its name]. Each [(label, by_value)] of [requires] tells whether
    the file wrote a package value ([true]) or a label string ([false]).

    The checks are those of steps 2, 5, 6 and 7 of the reference ("Checks") that do not depend
    on the type of a language value, in that order, and the error is the message of the first
    that fails, as the reference writes it, [NAME: …] or [package: invalid package name NAME].
    A label string of [requires] whose project is [project] is refused; a package value is
    not. Raises [Invalid_argument] when [project] is not a name. *)
val make :
  project:string ->
  name:string ->
  build:written list ->
  commands:string list ->
  requires:(string * bool) list ->
  (t, string) result

(** {2 Fields that are still values of the language}

    {!Package_native} reads the fields from values whose types it checks. The reference checks
    the type and the validity of one item before those of the next, so the fields are read on
    demand, by the one checker: what a function or a sequence below raises, for a value of the
    wrong type, leaves {!check} as it is. *)

(** A placement. The three functions are called once each, in the order of the fields.
    [read_outputs] gives [None] for [:all]. *)
type unread_placement = {
  read_directory : unit -> string;
  read_outputs : unit -> string list option;
  read_target : unit -> string;
}

(** The fields of a package, as [make] takes them, in the order written. Each sequence is read
    once, item by item, after the fields that come before it in the record. *)
type unread = {
  placements : unread_placement Seq.t;
  command_names : string Seq.t;
  requirements : (string * bool) Seq.t;
}

(** The checks of {!make}, in the same order and with the same messages. *)
val check : project:string -> name:string -> unread -> (t, string) result

(** The same name and equal normalized fields. *)
val equal : t -> t -> bool

(** {1 The declarations of a package file} *)

(** What one package file declares.

    - [project], [product] and [layer] are those of the project of the file, read from its
      build file and from its directory; [layer] is the name of the layer's directory.
    - [packages] are sorted by name; no two have the same name.
    - [exports] holds one pair for each exported package, sorted by name; a package without a
      pair is private to its project. *)
type project = private {
  project : string;
  product : string;
  layer : string;
  packages : t list;
  exports : (string * visibility) list;
}

(** Sorts the packages and the exports. The error is for two packages of one name, two exports of
    one name, or an export of a name that no package has: none of them is a refusal of the
    reference, which the host makes before it calls this. *)
val project :
  project:string ->
  product:string ->
  layer:string ->
  exports:(string * visibility) list ->
  t list ->
  (project, string) result

(** The same project and product, equal packages and equal exports: "declarations are
    equal" in the reference. The layer takes no part: no node records it. *)
val equal_project : project -> project -> bool

(** The package of that name. *)
val find : project -> string -> t option

(** The export of the package of that name, if it has one. *)
val export : project -> string -> visibility option
