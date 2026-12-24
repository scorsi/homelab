(** [run backend ~run_directory ~helper_executable ~hidden] opens [backend] once
    in a prepared run with empty [work] and [out] directories. The directory
    and executable paths are absolute. The executable must dispatch its first
    argument to [helper] and must remain loadable with [hidden] in effect.

    [hidden] names host fixture directories and, for each, the name of a
    regular file in it. The caller verifies visibility of the same fixtures
    in a control run without those paths hidden. The list must be nonempty,
    ordered bytewise by path, and outside [run_directory].

    Prints one PASS or FAIL per behaviour and returns the failure count.
    The caller owns cleanup. Killing the runner during a call requires an
    external driver and is tested by the backend project's isolation suite. *)
val run :
  Test_backend.t ->
  run_directory:string ->
  helper_executable:string ->
  hidden:(string * string) list ->
  int

(** Dispatches a command role using the full argument vector including argv[0].
    A backend test executable calls this for command roles and calls [run]
    from its supervised runner role. Never returns. *)
val helper : string array -> 'a
