(** The decoder of the artifact report that [hlab-build artifacts] writes
    ([system/build-engine/docs/formats.md], "Artifact report").

    The package manager links no module of the engine: this is its own reader of the engine's
    format, written from the format document. It is strict: a report that the engine cannot
    have written is refused, never repaired. *)

(** The kind of an artifact, as the engine's specifications have it. *)
type kind = Executable | Static_archive | Log | Specific of string * string

(** What built the artifacts of a target: no toolchain, for a rule whose exports are selected
    source files, or the toolchain of its rule and the platform that this toolchain declares
    as its [target]. *)
type producer = No_toolchain | Toolchain of { toolchain : string; platform : string }

(** An export of a target. [name] is its output name and [reference] the blob of its bytes.
    [requirements] are strictly ascending under {!Package_node.compare_requirement}. *)
type artifact = {
  name : string;
  kind : kind;
  role : string;
  abi : string option;
  executable : bool;
  reference : Cas_ref.blob;
  requirements : Package_node.requirement list;
}

(** A requested target: its label [PROJECT:TARGET] and its exports, strictly ascending by
    name. *)
type target = { label : string; producer : producer; artifacts : artifact list }

(** [targets] are strictly ascending by label. *)
type t = { consumer : string; targets : target list }

(** The report that the bytes are, or the message of the first fault in the order of the
    bytes:

    - [not an artifact report]: fewer than 6 bytes, bytes 0 to 3 that are not [HBLD], or a
      kind that is not [7];
    - [unknown artifact report version V];
    - [truncated]: the bytes end inside a field, or a [str] or a [list] is longer than the
      bytes that remain can hold;
    - [invalid UTF-8]: a [str] that is not valid UTF-8;
    - [invalid consumer]: not a name;
    - [no target]: an empty list of targets, once its count is read. The engine is asked for one
      label at least;
    - [invalid label]: a target label that is not [PROJECT:TARGET];
    - [targets are not in canonical order];
    - [unknown producer tag N]; [invalid toolchain name], for a toolchain that is not a name;
      [invalid platform], for a text that the engine's catalog refuses as a [target]: empty, or
      with another byte than the ASCII letters, the digits, [_], [-] and [.]. Its length is not
      bounded: it need not be a platform that a candidate may have;
    - [invalid output name]: a name that is empty, [.] or [..], or holds NUL or [/];
    - [artifacts of LABEL are not in canonical order];
    - [unknown kind tag N]; [unknown abi tag N]; [invalid executable flag];
    - [invalid reference]: 42 bytes that are not a blob reference;
    - [unknown requirement tag N];
    - [invalid requirements of NAME of LABEL]: a requirement that the engine refuses for an
      export (a [Beside] that names the artifact itself, a capability name that is not a name
      or a capability path that is not valid) or a list that is not strictly ascending;
    - once the artifacts of a target are read, [invalid requirements of NAME of LABEL] for
      the first artifact, in order, one of whose [Beside] names no artifact of the target;
    - [trailing bytes]. *)
val decode : string -> (t, string) result

(** The target of that label. *)
val find : t -> string -> target option
