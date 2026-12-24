type kind = Executable | Static_archive | Log | Specific of string * string

val c_header : kind
(** [Specific ("c", "header")], independent of the producing backend. *)

val data : kind
(** [Specific ("files", "data")], a plain file that no backend consumes. *)

(** [Specific ("c", "object")], a native object with the C ABI. *)

(** What an artifact needs where it runs, beyond its own bytes
    ([docs/rules.md], "Runtime requirements"). A requirement has one source:
    the backend that promises the artifact derives it from the declaration and
    from its own implementation. No declaration field holds one. *)
type requirement =
  | Beside of string
  (** [Beside name]: the export [name] of the artifact's own target is an
      entry, under that name, of the directory that holds the artifact, with
      its bytes and its executable flag. [name] is the output name of another
      export of the same target, never of the artifact itself. Nothing is said
      of the file name of the artifact. *)
  | Capability of { name : string; path : string }
  (** The platform provides, at the absolute path [path], what the capability
      name [name] denotes. [name] satisfies {!capability_name} and [path]
      {!capability_path}. *)

val posix_shell : string
(** ["posix-shell"], the capability name of an executable that implements the
    POSIX [sh] utility. Capability names are defined here, in the engine, and
    listed in [docs/rules.md]: whatever links the engine writes the same token,
    and no rules project defines one. *)

(** Whether the text is a name as projects and targets have:
    [[a-z][a-z0-9-]{0,63}]. *)
val capability_name : string -> bool

(** Whether the text is [/] followed by a relative path: valid UTF-8 without
    NUL, whose components between [/] are neither empty, [.] nor [..]. [/]
    alone, a doubled or final [/] and a path that does not start with [/] are
    refused. *)
val capability_path : string -> bool

(** The canonical order. [Beside] precedes [Capability]; two [Beside] compare
    as their names, bytewise; two [Capability] compare as their names,
    bytewise, then as their paths, bytewise. It returns [0] exactly for equal
    requirements. *)
val compare_requirement : requirement -> requirement -> int

(** The backend's promise. [name] is a file name; [role] describes how the
    artifact is consumed (for example, as a named library). *)
type spec = {
  name : string;
  kind : kind;
  role : string;
  abi : string option;
  executable : bool;
  requirements : requirement list;
  (** Strictly ascending under {!compare_requirement}, hence without
      repetition: equal promises are equal values. There is no default. [[]]
      states that the backend promises no requirement, and is written like any
      other list. *)
}

(** [check_requirements ~outputs spec] checks the requirements of [spec]
    against [outputs], the output names of the exports of its target, [spec]'s
    own name included. The error is the reason alone, which names neither the
    target nor the artifact; texts written ["…"] below are printed as [%S]
    prints them. The checks are made in this order, and the first failure is
    the error:

    + each requirement, in the order of the list:
      - [Beside n] where [n] is [spec.name]:
        [beside "n" is the artifact itself];
      - [Beside n] where [n] is not in [outputs]:
        [beside "n" is not an export of the target];
      - [Capability {name; path}] where [name] fails {!capability_name}:
        [invalid capability name "name"];
      - [Capability {name; path}] where [path] fails {!capability_path}:
        [invalid path "path" of capability name];
    + the first requirement equal to an earlier one of the list:
      [REQUIREMENT is repeated];
    + the first requirement that precedes its predecessor under
      {!compare_requirement}: [REQUIREMENT is out of order].

    [REQUIREMENT] is [beside "n"] or [capability name at "path"]. *)
val check_requirements : outputs:string list -> spec -> (unit, string) result

(** A graph reference identifies a promised output before its blob is known. *)
type origin = { producer : string; output : spec }

(** A specification bound to the blob of its artifact. The artifact that a build
    binds for an export of a target, whether its action ran, was found in the
    index or is a selected source, has the specification that the graph holds
    for that export, runtime requirements included: a host that links the
    engine reads them with {!spec}. *)
type t

val bind : spec -> Cas_ref.blob -> t

(** Bind an output that [plan] is told to assume, after matching its name with
    an export of its target, under the executable flag given with the
    assumption: that flag, not the promised one, keys the artifact in the
    actions that consume it. Nothing else binds this way. The index refuses an
    entry whose flag differs from the specification, the executor an output
    whose mode does, and both results are bound with {!bind}. The requirements
    are those of the specification: no record holds any. *)
val bind_recorded : spec -> executable:bool -> Cas_ref.blob -> t

(** The specification given to {!bind}; after {!bind_recorded}, the same with
    the recorded executable flag. *)
val spec : t -> spec
val reference : t -> Cas_ref.blob
