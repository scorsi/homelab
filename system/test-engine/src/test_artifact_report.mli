(** The decoder of the artifact report that [hlab-build artifacts] writes
    ([system/build-engine/docs/formats.md], "Artifact report").

    The test product links no module of the engine: this is its own reader of the engine's
    format, written from the format document. It is strict: a report that the engine cannot
    have written is refused, never repaired. *)

(** The kind of an artifact, as the engine's specifications have it. *)
type kind = Executable | Static_archive | Log | Specific of string * string

(** An export of a target: its output name, its kind, whether it is executable and the blob
    of its bytes. The role, the ABI and the runtime requirements of the report are read,
    checked and not kept. *)
type artifact = { name : string; kind : kind; executable : bool; reference : Cas_ref.blob }

(** A requested target: its label and its exports, strictly ascending by name. *)
type target = { label : string; artifacts : artifact list }

(** [targets] are strictly ascending by label. *)
type t = { consumer : string; targets : target list }

(** The report that the bytes are, or the message of the first fault in the order of the
    bytes, with the texts of the package manager's decoder of the same format
    ([system/package-manager/src/artifact_report.mli]), and one of its own: [number too large],
    for a reference whose size is above the largest of the test product, where the other
    decoder accepts the reference. A report that [decode] gives holds no such size. *)
val decode : string -> (t, string) result

(** The target of that label. *)
val find : t -> string -> target option
