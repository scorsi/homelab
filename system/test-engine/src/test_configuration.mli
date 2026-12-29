(** What the configuration of the test command states ([system/test-cli/docs/cli.md],
    "Configuration"), and the six rules of its paths ("The paths of a request"). *)

(** The device and the number of a file. *)
type identity = int * int

(** Every path is as the file writes it. *)
type t = {
  file : string;  (** the configuration itself: an absolute path, which nothing here reads *)
  identity : identity;  (** of the file that was read *)
  limits : Test_projects.limits;
  language_library : string;
  namespace_projects : string list;
  capabilities : (string * bool) list;  (** each stated capability: its name, whether present *)
  hidden_paths : string list;
  hlab_build : string;
  build_config : string;
  hlab_package : string;
  package_config : string;
  store : string;
  index : string;
  passes : string;
  scratch : string;
  work : string;
}

(** The code and the text of a refusal. *)
type refusal = string * string

(** What the rules rest on: the configuration, its two files and its two programs. *)
type protected

(** What {!check} verified. [passes] is the path that the index of passes resolved to, which is where
    the rules looked. *)
type verified = { passes : string; protected : protected list }

(** [check configuration ~workspace] looks at the six rules, in their order, on where each path
    leads now, and gives what it verified. The first fault is a refusal of the code [config]; a path that cannot be
    resolved for another reason than a part that does not exist is one of the code [system].

    [work_at] is the path that [work] resolved to, for whoever holds its lock: that path is the one
    looked at. It creates, locks and removes nothing. *)
val check : ?work_at:string -> t -> workspace:string -> (verified, refusal) result

(** [check_hidden configuration verified ~hidden] looks again, before the first run: each thing that
    is read or run must still be what was verified, and be covered by a path of [hidden], the list
    that the runs are given, that a line [hidden-path] states. Nothing is added to that list. *)
val check_hidden : t -> verified -> hidden:string list -> (unit, refusal) result
