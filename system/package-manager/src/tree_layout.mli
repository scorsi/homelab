(** Paths of files that share one tree: the rules that a package tree and a root have in common
    ([docs/candidates.md], "Checks"). Paths are tree paths. *)

(** The directories that hold a path, the outermost first: [["a"; "a/b"]] for [a/b/c]. The root
    of the tree is not listed. *)
val directories : string -> string list

(** Of the files of one tree, the bytewise first whose path is a directory of another. *)
val file_and_directory : string list -> string option

(** [crowded ~most files] looks for a directory with more than [most] entries, files and
    directories together, in the tree that has exactly these files, distinct paths of which
    none is a directory of another. The result is its path and the count of its entries: [.]
    when the root is such a directory, and otherwise the bytewise first. *)
val crowded : most:int -> string list -> (string * int) option

(** [exceeds ~most files] tells whether the tree that has exactly these files, distinct paths of
    which none is a directory of another, has more than [most] entries: the files, and each
    directory that holds them once, the root not counted. The count stops beyond [most]. *)
val exceeds : most:int -> string list -> bool

(** [collision packages] looks for a path that two of the packages provide: a file of both, or a
    file of one that is a directory of the other. Each package is a label and the paths of its
    files; the labels are distinct, and no path of a package is a directory of another path of
    it. The result is [(a, b, path)] for the bytewise first such file path, with the bytewise
    first pair of labels that provide it, [a] before [b]. *)
val collision : (string * string list) list -> (string * string * string) option
