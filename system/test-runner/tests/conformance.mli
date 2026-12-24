type group = Start | Run | Read_and_export | Isolation | Time_and_loss
type hidden_path = Directory of string * string | File of string | Link_to_file of string

(** [run backend ~groups ~run_directory ~helper_executable ~hidden] opens
    the backend once in a prepared run with empty [work] and [out] directories.
    Paths are absolute. The executable dispatches its first argument to
    [helper] and must remain loadable with [hidden] in effect.

    The isolation group needs a fixture of each kind, outside the run.
    [Directory (path, entry)] names a directory and a regular file in it.
    The caller verifies visibility in a control run.

    The fake backend is given [Start; Read_and_export; Time_and_loss] and
    an empty hidden list. Its scripts perform the effects of [mutate],
    [tree], [write], [fifo], [chmod], [restore], [modes], and refuse [status] in a root
    closed by permissions.

    Prints one PASS or FAIL per behaviour and returns the failure count.
    The caller owns cleanup. [Time_and_loss] here shows its past-deadline
    line; the backend project's isolation suite shows its runner-death line. *)
val run :
  Test_backend.t ->
  groups:group list ->
  run_directory:string ->
  helper_executable:string ->
  hidden:hidden_path list ->
  int

(** Dispatches a command role using the full argument vector including
    argv[0]. A backend test executable calls this for command roles and
    calls [run] from its supervised runner role. Never returns. *)
val helper : string array -> 'a
