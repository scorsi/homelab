(** The checks of a candidate, without a store and without a process
    ([docs/candidates.md], "The package graph" and "Checks").

    Everything here is a function of declarations and of artifact reports: it reads no file
    and writes nothing. The messages are those of the reference, without [error package ]. *)

(** {1 The package graph} *)

(** What the graph needs to know of a project of the index. [where] is the directory of the
    project as the index names it. *)
type project = { product : string; layer : string; where : string; has_package_file : bool }

(** A package of the candidate: its label and its declaration. *)
type resolved = { label : string; declaration : Package_declaration.t }

(** Why the graph could not be resolved: a refusal of the reference, whose text is given, or
    the failure of the evaluation of a package file, as [evaluate] returned it. *)
type 'e graph_failure = Refused of string | Evaluation of 'e

(** [graph ~project ~evaluate named] resolves the named labels and, transitively, what they
    require.

    - [project name] is the project of the index of that name, and none for an unknown one.
      An external project is given without package file.
    - [evaluate name] is the declarations of the package file of the project. It is called
      at most once for each project, when the project is first needed, and only for a project
      that [project] gives with [has_package_file].
    - [named] are labels, in any order, possibly repeated. Raises [Invalid_argument] for a
      text that is not a label.

    The result holds each package once, each after those that it requires, in the order in
    which the depth-first resolution of the reference completes them. The error is the first
    refusal in the order of the reference. *)
val graph :
  project:(string -> project option) ->
  evaluate:(string -> (Package_declaration.project, 'e) result) ->
  string list ->
  (resolved list, 'e graph_failure) result

(** {1 Requests to the engine} *)

(** For each project that holds a package of the list with at least one placement, in
    bytewise order of project names: the project, which is the consumer, and the target
    labels that the placements of its packages name, each once, in bytewise order. *)
val requests : resolved list -> (string * string list) list

(** {1 Checks} *)

(** A file of a package tree: its tree path, the executable flag of its entry and the blob of
    its bytes. *)
type placed = { path : string; executable : bool; reference : Cas_ref.blob }

(** A package that passed every check: its label, the payload of its node, and its files,
    strictly ascending by path, bytewise. [files] is what the package tree is written from and
    [node] says nothing of it twice: [node.commands] are the paths of the commands, each an
    executable file of [files], and [node.artifacts] are, in the order of [files], the files
    whose artifact states at least one requirement, each with those requirements in canonical
    order ([docs/candidates.md], "The plan, the tree and the node"). *)
type planned = { label : string; node : Package_node.package; files : placed list }

(** [plan ~platform packages ~reports] makes checks 1 to 6 of the reference, in its order: for
    each package, check 5 looks at each directory of the layout of [files], then at the count of
    the entries of its tree, then at the size of the payload.

    - [packages] is the result of {!graph}.
    - [reports] holds the report of each consumer of {!requests}, under the name of the
      project. Raises [Invalid_argument] when a report is absent or lacks a label that
      {!requests} asks for: the caller checks the reports first
      ([docs/candidates.md], "Running the engine").

    The result has the packages in the order of [packages]. *)
val plan :
  platform:string ->
  resolved list ->
  reports:(string * Artifact_report.t) list ->
  (planned list, string) result

(** The payload of the candidate node for these named labels, sorted and without repetition,
    or the refusal of check 7. Raises [Invalid_argument] for a platform, a revision or a
    label that is not one, and for no label. *)
val candidate :
  platform:string -> revision:string -> string list -> (Package_node.candidate, string) result
