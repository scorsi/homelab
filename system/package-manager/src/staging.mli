(** Private directories in which a command writes what is not finished yet, and their removal
    ([docs/installation.md], "Failure"). A failure of the system is [Unix.Unix_error], whose
    argument is the path. *)

(** A directory that this command created, then opened by its path. It stays open until {!run}
    ends. *)
type t

val directory : t -> Directory.t
val path : t -> string

(** The count of bytes that follow the prefix in the name of a directory. *)
val suffix_length : int

(** Creates a directory in the one that {!run} was given, with mode [0700] whatever the umask,
    named [prefix] followed by a dot and six characters: a name that did not exist. The path is
    recorded, for {!run} to remove, then the directory is opened. When the opening fails, its
    failure is raised and {!run} removes what is at the path if it is an empty directory. *)
type create = prefix:string -> t

(** Removes the directory and all that it holds. The error is the line to report,
    [cannot remove PATH: REASON]. Only what was opened is removed: the directory is
    emptied through its descriptor, and its path is removed only while it leads to it. A
    directory that was removed is not looked for again. [Out_of_memory] is a failure of the
    removal like one of the system, with the reason [out of memory]. *)
val remove : t -> (unit, string) result

(** The directory was given another name on purpose: it is no longer removed. *)
val keep : t -> unit

(** [run parent use] runs [use], then attempts to remove every directory that it created and that
    was neither removed nor kept, one that could not be opened included. It gives what [use]
    returned or raised, and the lines for the directories that could not be removed. A process
    that is killed may leave its directories. *)
val run : string -> (create -> 'a) -> ('a, exn) result * string list
