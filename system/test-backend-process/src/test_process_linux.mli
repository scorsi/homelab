(** The Linux calls of the [process] backend that neither OCaml's library nor [Test_linux]
    gives: the stubs of [test_process_linux_stubs.c]. A failure of the system is
    [Unix.Unix_error], whose function name is the name of the call. The functions are for the
    processes of one command ([docs/process.md], "A command"). *)

(** Makes a user namespace, a mount namespace and a process namespace ([unshare] with
    [CLONE_NEWUSER], [CLONE_NEWNS] and [CLONE_NEWPID]). The calling process enters the first
    two; its next child is the first process of the third. *)
val unshare_namespaces : unit -> unit

(** Makes every mount of the calling process's mount namespace private: nothing that is
    mounted there reaches another namespace ([mount] with [MS_REC] and [MS_PRIVATE] on [/]). *)
val make_mounts_private : unit -> unit

(** Makes every mount of the namespace read-only ([mount_setattr] on [/] with [AT_RECURSIVE]
    and [MOUNT_ATTR_RDONLY]). *)
val make_all_read_only : unit -> unit

(** [mount_empty_directory path] mounts a new, empty, read-only file system on a directory
    ([mount] of [tmpfs] with the mode [0555], then [mount_setattr]). *)
val mount_empty_directory : string -> unit

(** [make_directory_in_empty path name] creates a directory in a file system that
    {!mount_empty_directory} mounted, which it makes writable for the call. *)
val make_directory_in_empty : string -> string -> unit

(** [bind descriptor path ~writable] makes the file or the directory that an open descriptor
    names appear at [path], as a mount of its own, read-only unless [writable] ([mount] with
    [MS_BIND] from [/proc/self/fd/N], then [mount_setattr]). The descriptor may name what a
    mount now hides. *)
val bind : Unix.file_descr -> string -> writable:bool -> unit

(** [open_path ~follow path] opens a file or a directory to name it, not to read it ([open]
    with [O_PATH]). With [follow], it is what the path leads to through its symbolic links,
    the last component included; without, a last component that is a link is refused
    ([O_NOFOLLOW]). *)
val open_path : follow:bool -> string -> Unix.file_descr

(** Mounts the [/proc] of the calling process's process namespace on [/proc] ([mount] of
    [proc]). *)
val mount_proc : unit -> unit

(** Sets the soft limit of the data size of the calling process to its hard limit
    ([getrlimit], [setrlimit] of [RLIMIT_DATA]). *)
val lift_data_limit : unit -> unit

(** Makes the calling process, and what it executes, gain no privilege from a program that
    carries capabilities or sets its user on execution ([prctl] with [PR_SET_NO_NEW_PRIVS]).
    It is for the command, before its [execve]. *)
val no_new_privileges : unit -> unit

(** Drops every capability of the calling process, in each of its sets ([capset]). It is for
    the command, before it enters its root: it must have no more than the program that it
    executes will. *)
val drop_capabilities : unit -> unit

(** Sends [SIGKILL] to the process of a descriptor that [Test_linux.pidfd_open] gave
    ([pidfd_send_signal]). *)
val pidfd_kill : Unix.file_descr -> unit

(** [open_regular_at directory name] opens an entry of an open directory to read it, without
    following a symbolic link and without blocking, and refuses with [EINVAL] what is no
    regular file ([openat], [fstat]). It is how a file is opened to be copied. *)
val open_regular_at : Unix.file_descr -> string -> Unix.file_descr

(** [open_beneath directory path] opens a regular file below an open directory to read it,
    following no symbolic link in any component and crossing no mount ([openat2] with
    [RESOLVE_BENEATH], [RESOLVE_NO_SYMLINKS] and [RESOLVE_NO_XDEV]). A file of another type is
    refused without blocking, with [EINVAL]. *)
val open_beneath : Unix.file_descr -> string -> Unix.file_descr

(** [make_link_at directory name target] creates a symbolic link ([symlinkat]), and
    [read_link_at directory name] reads one ([readlinkat]). *)
val make_link_at : Unix.file_descr -> string -> string -> unit
val read_link_at : Unix.file_descr -> string -> string
