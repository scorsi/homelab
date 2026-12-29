(** What the OCaml standard library does not give of Linux, for {!Test_work} and {!Test_run}:
    the stubs of [test_linux_stubs.c]. A failure of the system is [Unix.Unix_error], whose
    function name is the name of the system call, as [docs/runs.md] writes it. No function here
    retries a call that a signal interrupted, unless it says so.

    The other calls of [docs/runs.md] are those of the [Unix] library, whose errors bear the
    name of the function and not of the system call: [fork] ([clone]), [waitpid] ([wait4]),
    [kill], [pipe ~cloexec:true] ([pipe2]), [dup2] ([dup3]), [select] ([pselect6]), [openfile]
    ([openat]), [fchmod], [fstat], [chdir], [umask], [setsid], [readlink], [realpath],
    [_exit] ([exit_group]). A diagnostic names the system call. *)

(** {1 Time and signals} *)

(** Seconds on [CLOCK_MONOTONIC]. *)
val monotonic_time : unit -> float

(** The system's number of a signal that [Unix] or [Sys] names, and the number itself for one
    that they do not name. *)
val signal_number : int -> int

(** [reset_signals ~ignore_pipe] gives every signal its default action, but [SIGPIPE], which
    is ignored when [ignore_pipe], then blocks none ([rt_sigaction] for each signal from 1 to 64
    but [SIGKILL] and [SIGSTOP], then [rt_sigprocmask]). No failure is reported. *)
val reset_signals : ignore_pipe:bool -> unit

(** The signals that a process blocks. *)
type signal_mask

(** Blocks every signal and gives the mask that the process had ([rt_sigprocmask]). *)
val block_signals : unit -> signal_mask

(** Gives the process a mask back ([rt_sigprocmask]). *)
val restore_signals : signal_mask -> unit

(** Runs the handlers of the signals that the runtime noted and has not handled, in the order
    of their numbers, each taken off the runtime's table first, whether its signal is blocked
    or not. It is for a process that has blocked every signal and is about to fork: none is
    then left for the child to handle, and none can be noted before the fork. The runtime
    blocks a signal around its handler ([rt_sigprocmask], twice for each).

    A handler that raises ends the call with its exception: the signals that were not handled
    yet stay noted. It reads the runtime's own table ([caml_pending_signals]) and calls
    [caml_execute_signal_res]: it is tied to the pinned runtime. *)
val run_noted_handlers : unit -> unit

(** {1 Processes and namespaces} *)

(** Asks that the calling process be killed, with [SIGKILL], when the thread that created it
    ends ([prctl] with [PR_SET_PDEATHSIG]). It changes nothing for a parent that already
    ended. *)
val die_with_parent : unit -> unit

(** Makes the calling process the leader of a process group of its own ([setpgid] of itself to
    itself): a signal that is sent to the group that it leaves no longer reaches it. *)
val leave_process_group : unit -> unit

(** Makes a user namespace, a process namespace and an IPC namespace ([unshare] with
    [CLONE_NEWUSER], [CLONE_NEWPID] and [CLONE_NEWIPC]). The calling process enters the user
    and the IPC namespaces; its next child is the first process of the process namespace. *)
val unshare_namespaces : unit -> unit

(** A descriptor of a process, closed on execution, that [select] gives as readable once the
    process has ended ([pidfd_open]). The process need not be a child. *)
val pidfd_open : int -> Unix.file_descr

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

(** {1 Starting a program} *)

(** What [execve] takes, the path, the arguments and the environment, copied out of the OCaml
    heap. It is never freed: it is made in a process that executes or ends. *)
type execution

(** [prepare_execution path arguments environment] copies the three. It is called before the
    memory bound is set (X5 of [docs/runs.md]), so that {!execute} allocates nothing. Raises
    [Unix.Unix_error (EINVAL, "execve", _)] for a string that holds a NUL byte. *)
val prepare_execution : string -> string array -> string array -> execution

(** [execute execution] calls [execve] and allocates nothing before it. It returns only by
    raising the [Unix.Unix_error] of a call that failed. *)
val execute : execution -> unit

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

(** [open_directory_at directory name] opens the directory [name] of a directory to read it,
    and fails when [name] is a symbolic link or a directory on which something is mounted
    ([openat2] with [RESOLVE_BENEATH], [RESOLVE_NO_SYMLINKS] and [RESOLVE_NO_XDEV]). *)
val open_directory_at : Unix.file_descr -> string -> Unix.file_descr

(** The same, to name the directory and not to read it ([O_PATH]): it needs no permission on
    the directory, and still refuses a link and a mount. *)
val open_directory_path_at : Unix.file_descr -> string -> Unix.file_descr

(** [open_beneath directory path ~read] opens what is at a path of several components below an
    open directory, following no symbolic link in any component and crossing no mount
    ([openat2] with [RESOLVE_BENEATH], [RESOLVE_NO_SYMLINKS] and [RESOLVE_NO_XDEV]): to read
    it, without blocking, when [read], and only to look at it otherwise ([O_PATH]). A symbolic
    link in the way is [ELOOP], a mount [EXDEV]. The type of what was opened is the caller's to
    look at, with [Unix.fstat]. *)
val open_beneath : Unix.file_descr -> string -> read:bool -> Unix.file_descr

(** [open_entry_at parent name ~directory] opens an entry of an open directory to read it,
    following no symbolic link, which is [ELOOP], and entering what is mounted there
    ([openat2] with [RESOLVE_BENEATH] and [RESOLVE_NO_SYMLINKS]): a directory alone when
    [directory], and otherwise without blocking. The type of what was opened is the caller's to
    look at. It is how what a copy of a workspace names is opened ([docs/planning.md], "How a
    copy is read"). *)
val open_entry_at : Unix.file_descr -> string -> directory:bool -> Unix.file_descr

(** [open_no_follow path] opens what is at a path to read it, without blocking: its last
    component is not followed when it is a symbolic link, which is [ELOOP], and what the path
    is mounted on is not looked at ([openat] with [O_RDONLY], [O_NOFOLLOW], [O_NONBLOCK] and
    [O_CLOEXEC]). The type of what was opened is the caller's to look at. It is how a build file
    or a source of a workspace is opened ([docs/test-files.md], "Projects and the index"). *)
val open_no_follow : string -> Unix.file_descr

(** [rename_at source name target new_name] renames an entry of an open directory to an entry
    of another, which it replaces ([renameat2] without flag). Neither name is followed when it
    is a symbolic link. *)
val rename_at : Unix.file_descr -> string -> Unix.file_descr -> string -> unit

(** Every name of a directory but [.] and [..], in no order, from its start whatever was read
    before ([getdents64]). An error while reading is raised, never taken for the end. *)
val names : Unix.file_descr -> string list

(** The device and the file number of an open file ([fstat]), and of the entry [name] of a
    directory, a symbolic link being looked at itself ([newfstatat]). *)
val identity : Unix.file_descr -> int * int
val identity_at : Unix.file_descr -> string -> int * int

(** What is at an entry, a symbolic link being looked at itself ([fstatat]): the mode, with the
    type of the file. *)
val mode_at : Unix.file_descr -> string -> int

(** What {!mode_at} and {!identity_at} give, by one look: the mode, the device and the file
    number. *)
val look_at : Unix.file_descr -> string -> int * int * int

(** [chmod_opened opened mode] sets the permission bits of what {!open_directory_path_at} opened,
    whatever is at its name now ([fchmodat] of its entry under [/proc/self/fd]). *)
val chmod_opened : Unix.file_descr -> int -> unit

(** [make_directory_at directory name mode] ([mkdirat]). *)
val make_directory_at : Unix.file_descr -> string -> int -> unit

(** [create_at directory name mode] creates a regular file that does not exist and opens it to
    read and to write ([openat] with [O_CREAT], [O_EXCL], [O_NOFOLLOW] and [O_RDWR]). *)
val create_at : Unix.file_descr -> string -> int -> Unix.file_descr

(** [read_at descriptor ~offset ~length] is the bytes of a file from [offset], at most [length]
    of them, fewer only at the end of the file ([pread]). *)
val read_at : Unix.file_descr -> offset:int -> length:int -> string

(** [unlink_at directory name ~directory:is_directory] removes an entry, an empty directory
    when [is_directory], anything else otherwise ([unlinkat]). *)
val unlink_at : Unix.file_descr -> string -> directory:bool -> unit
