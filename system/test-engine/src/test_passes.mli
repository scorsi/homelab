(** The index of passes ([docs/reuse.md], "The index of passes"): an evictable directory that
    maps the key of a run to the files of a run that passed, which are blobs of a store.

    Every error is [code, text]: [pass-index], [pass-index-corrupt], [store] or
    [store-corrupt], with the text of the reference or the store's message. *)

type t

(** [open_ path] opens the index at an absolute path, and creates it with its format file when
    nothing is there. *)
val open_ : string -> (t, string * string) result

(** The files of a pass: each name with the blob of its bytes, strictly ascending by name. *)
type files = (string * Cas_ref.blob) list

(** The bytes of an entry, and the key and the files that bytes are, or the text of
    [pass-index-corrupt] without a file name. [encode] raises [Invalid_argument] for names that
    are not strictly ascending. *)
val encode : Test_key.t -> files -> string
val decode : string -> (Test_key.t * files, string) result

type lookup = Hit of files | Miss

(** [lookup index store key ~names] looks for a pass of the key whose files have exactly
    [names]: a miss when there is no entry or when the store lacks one of its blobs, an error
    when the entry is not one or does not have those names. It writes nothing. *)
val lookup :
  t -> Store.store -> Test_key.t -> names:string list -> (lookup, string * string) result

(** [publish index store key files] records a pass whose files are at the absolute paths
    given, each under its name: it puts each in the store, then writes the entry and renames it
    into place. It gives the files recorded.

    Raises [Invalid_argument] for two files of one name. *)
val publish :
  t -> Store.store -> Test_key.t -> (string * string) list -> (files, string * string) result

(** [restore store files ~into] writes each file of a pass, verified, under its name in the
    existing directory [into], where no entry of these names exists. *)
val restore : Store.store -> files -> into:string -> (unit, string * string) result
