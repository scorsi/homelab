(** What the OCaml standard library does not give of Linux, for {!Test_work} and {!Test_run}:
    the stubs of [test_linux_stubs.c]. A failure of the system is [Unix.Unix_error], whose
    function name is the name of the call as [docs/runs.md] writes it. No function here retries
    a call that a signal interrupted, unless it says so.

    The other calls of [docs/runs.md] are those of the [Unix] library: [fork], [waitpid],
    [pipe ~cloexec:true], [dup2], [chdir], [umask], [setsid], [execve], [select], [readlink],
    [realpath], [_exit]. *)

(** {1 Time and signals} *)

(** Seconds on [CLOCK_MONOTONIC]. *)
val monotonic_time : unit -> float

(** The system's number of a signal that [Unix] or [Sys] names, and the number itself for one
    that they do not name. *)
val signal_number : int -> int

(** Gives every signal its default action and blocks none ([sigaction], [sigprocmask]). The
    signals that cannot be changed are left alone. *)
val reset_signals : unit -> unit

(** {1 Processes and namespaces} *)

(** Asks that the calling process be killed, with [SIGKILL], when the thread that created it
    ends ([prctl] with [PR_SET_PDEATHSIG]). It changes nothing for a parent that already
    ended. *)
val die_with_parent : unit -> unit

(** Makes a user namespace, a process namespace and an IPC namespace ([unshare] with
    [CLONE_NEWUSER], [CLONE_NEWPID] and [CLONE_NEWIPC]). The calling process enters the user
    and the IPC namespaces; its next child is the first process of the process namespace. *)
val unshare_namespaces : unit -> unit

(** A descriptor of a process, closed on execution, that [select] gives as readable once the
    process has ended ([pidfd_open]). The process need not be a child. *)
val pidfd_open : int -> Unix.file_descr

(** Sends [SIGKILL] to the process of a descriptor of {!pidfd_open} ([pidfd_send_signal]). *)
val pidfd_kill : Unix.file_descr -> unit

(** Sends [SIGKILL] to every process that the caller may signal but itself ([kill] with [-1]).
    "No such process" is not a failure. *)
val kill_all : unit -> unit

(** Closes every descriptor from the one given ([close_range]). *)
val close_from : int -> unit

(** [duplicate_closing descriptor number] makes [number] name what [descriptor] names, closed
    on execution ([dup3] with [O_CLOEXEC]). *)
val duplicate_closing : Unix.file_descr -> int -> unit

(** Sets the soft limit of [RLIMIT_DATA] of the calling process, in bytes, and leaves its hard
    limit ([getrlimit], [setrlimit]). *)
val set_data_limit : int -> unit

(** {1 Locks} *)

(** Takes an exclusive lock on an open file and waits for it ([flock] with [LOCK_EX]). It
    makes the call again when a signal interrupts it. The lock belongs to the open file: it
    lasts until every descriptor of it is closed, those that children inherited included. *)
val lock_exclusive : Unix.file_descr -> unit

(** {1 Directories and their entries}

    Calls that name an entry by the directory that holds it, an open descriptor, and by its
    name there. Every descriptor is closed on execution. *)

(** Opens a directory to read it, not through a symbolic link. *)
val open_directory : string -> Unix.file_descr

(** [open_directory_at directory name] opens the directory [name] of a directory, and fails
    when [name] is a symbolic link or a directory on which something is mounted ([openat2] with
    [RESOLVE_BENEATH], [RESOLVE_NO_SYMLINKS] and [RESOLVE_NO_XDEV]). *)
val open_directory_at : Unix.file_descr -> string -> Unix.file_descr

(** Every name of a directory but [.] and [..], in no order, from its start whatever was read
    before ([getdents64]). An error while reading is raised, never taken for the end. *)
val names : Unix.file_descr -> string list

(** The device and the file number of an open file ([fstat]). *)
val identity : Unix.file_descr -> int * int

(** What is at an entry, a symbolic link being looked at itself ([fstatat]): the mode, with the
    type of the file. *)
val mode_at : Unix.file_descr -> string -> int

(** [chmod_at directory name mode] sets the permission bits of an entry that is not a symbolic
    link ([fchmodat]). *)
val chmod_at : Unix.file_descr -> string -> int -> unit

(** [make_directory_at directory name mode] ([mkdirat]). *)
val make_directory_at : Unix.file_descr -> string -> int -> unit

(** [create_at directory name mode] creates a regular file that does not exist and opens it to
    read and to write ([openat] with [O_CREAT], [O_EXCL], [O_NOFOLLOW] and [O_RDWR]). *)
val create_at : Unix.file_descr -> string -> int -> Unix.file_descr

(** [open_regular_at directory name] opens a regular file to read it. A symbolic link is not
    followed, and a file of another type is refused without blocking, with [EINVAL] ([openat]
    with [O_NOFOLLOW] and [O_NONBLOCK], then [fstat]). *)
val open_regular_at : Unix.file_descr -> string -> Unix.file_descr

(** [read_at descriptor ~offset ~length] is the bytes of a file from [offset], at most [length]
    of them, fewer only at the end of the file ([pread]). *)
val read_at : Unix.file_descr -> offset:int -> length:int -> string

(** [unlink_at directory name ~directory:is_directory] removes an entry, an empty directory
    when [is_directory], anything else otherwise ([unlinkat]). *)
val unlink_at : Unix.file_descr -> string -> directory:bool -> unit
