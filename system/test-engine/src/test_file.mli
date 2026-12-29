(** Test files and scenarios ([docs/test-files.md]): the host that evaluates a [test.sexp], the
    checks of its scenarios and what a scenario is. Nothing here starts a process or looks at a
    build graph. *)

(** A content of an environment. A label is [PROJECT:NAME]; [target] and each of [packages] is
    one. The last three come from the request and name no target. *)
type content =
  | File of { path : string; target : string; artifact : string }
  | Directory of { directory : string; target : string }
  | Root of { directory : string; packages : string list; platform : string }
      (** the packages in bytewise order *)
  | Workspace of {
      directory : string;
      projects : string list;
      entries : string list;
      fixtures : string list;
    }
      (** [:request :workspace]: a copy of what the three lists name of the workspace of the
          request, each in the order written. At least one names something. *)
  | Toolchains of { directory : string }
      (** [:request :toolchains]: the toolchain declaration and the pins of the workspace of the
          request *)
  | Build_config of { path : string }
      (** [:request :build-config]: the build configuration of the request *)

(** How a scenario is asked: with the workspace, its passes kept and reused; or by its name
    alone, each of its runs made each time and never kept. *)
type asked = With_workspace | By_name

type limits = { depth : int; memory_bytes : int; processor_ms : int }

(** A scenario that passed the checks of the reference. [environments] is in bytewise order of
    names, each with its contents in their order; [tests] is in the order written.
    [defined_at] is the place of the name of its [defscenario], its source being the absolute
    path of the test file. *)
type scenario = {
  name : string;
  label : string;  (** [PROJECT:NAME] *)
  asked : asked;
  backend : string;
  environments : (string * content list) list;
  grace_ms : int;
  limits : limits;
  namespace : string;
  runner : string;
  runner_memory_bytes : int;
  soft_deadline_ms : int;
  tests : string list;
  defined_at : Sexp_value.location;
}

(** [evaluate index modules project] evaluates the test file of a project, without capability
    and under the limits of the index, and checks each scenario that it defines: the scenarios
    in definition order, or the first diagnostic of the reference.

    Raises [Invalid_argument] for a project without test file. *)
val evaluate :
  Test_projects.t ->
  Test_projects.modules ->
  Test_projects.project ->
  (scenario list, Test_projects.diagnostic) result

(** [check ~project ~name ~defined_at value] is the scenario that a value is, or the text of
    the first check of the reference that fails, from check 0, that of the name, without
    [scenario NAME: ] before it. It is a function of its arguments. An integer above
    [max_int], the largest of the product, is refused as the reference says. *)
val check :
  project:string ->
  name:string ->
  defined_at:Sexp_value.location ->
  Sexp_budget.t ->
  Sexp_value.t ->
  (scenario, string) result

(** Whether a text is a label, and a test name. *)
val is_label : string -> bool
val is_test_name : string -> bool

(** Whether a text is an environment path other than [.], but for its being UTF-8, which a text of
    the language always is. *)
val is_file_path : string -> bool

(** A test name as one field of a line of the command, on either stream: a space, a line feed
    and a backslash are written [\ ], [\n] and [\\]. *)
val test_field : string -> string
