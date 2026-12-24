(** The index of passes ([docs/reuse.md], "The index of passes"): an evictable directory that
    maps the key of a run to the files of a run that passed, which are blobs of a store.

    Every error is [code, text]: [pass-index], [pass-index-corrupt], [store] or
    [store-corrupt], with the text of the reference or the store's message. *)

type t

(** [open_ path] opens the index at an absolute path, and creates it when nothing is there:
    whole beside its place, then renamed, so that a creation that is interrupted leaves nothing
    at [path]. It makes [entries] and [tmp] again when an index lacks them. What is there and
    is no index of passes, an empty directory included, is [pass-index]. *)
val open_ : string -> (t, string * string) result

(** The files of a pass: each name with the blob of its bytes, strictly ascending by name. *)
type files = (string * Cas_ref.blob) list

(** The bytes of an entry, and the key and the files that bytes are, or the message of the
    first check of the reference that fails ([docs/reuse.md], "Pass entry"): a text of
    [pass-index-corrupt] without a file name. [encode] raises [Invalid_argument] for what
    [decode] refuses of the files: names that are not UTF-8 in strictly ascending order, and a
    reference whose size is above the largest of the product. *)
val encode : Test_key.t -> files -> string
val decode : string -> (Test_key.t * files, string) result

type lookup = Hit of files | Miss

(** [lookup index store key ~names] looks for a pass of the key whose files have exactly
    [names]: a miss when there is no entry or when the store lacks one of its blobs, an error
    when what is at the place of the entry is not one or does not have those names. It reads
    of the entry one byte more, at most, than the names give it, asks the store for every
    blob, an error of the store coming before a miss, and writes nothing. *)
val lookup :
  t -> Store.store -> Test_key.t -> names:string list -> (lookup, string * string) result

(** [publish index store key files] records a pass whose files are at the absolute paths
    given, each under its name: it puts each in the store, in bytewise order of the names,
    then writes the entry and renames it into place. It gives the files recorded. Which names
    a pass has is the caller's: none is required.

    Every name is reached from the open directory of the index, following no symbolic link:
    nothing is written where a link at [tmp], [entries] or [entries/HH] leads. An error that
    comes after the rename, from a sync or a [close], is an error although the entry is there.
    After any error, and after the death of the caller at any instant, a lookup of the key
    gives a complete entry or a miss.

    Raises [Invalid_argument], before anything is stored, for two files of one name and for a
    name that is not UTF-8. *)
val publish :
  t -> Store.store -> Test_key.t -> (string * string) list -> (files, string * string) result

(** [restore store files ~into] writes each file of a pass, verified, under its name in the
    existing directory [into], where no entry of these names exists. It stops at its first
    failure and leaves the files that it wrote. *)
val restore : Store.store -> files -> into:string -> (unit, string * string) result
