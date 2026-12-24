(** The [process] backend ([docs/process.md]): environments that are directories of the run
    directory, whose commands are processes of the host in namespaces of their own. *)

(** The backend: its name is [process] and its host capability [unprivileged-namespaces]. *)
val backend : Test_backend.t
