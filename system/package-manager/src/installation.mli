(** The installation of a candidate from a store ([docs/installation.md]).

    It reads one store, which it never writes, and creates one directory. It evaluates
    nothing and starts no process. *)

(** One line of standard error: [error CODE MESSAGE]. [code] is [install], [node], [store] or
    [store-corrupt], or [system] when memory is exhausted. *)
type failure = { code : string; message : string }

(** What was installed: the node of each package of the root, in bytewise order of labels,
    and the candidate. *)
type installed = { packages : (string * Cas_ref.node) list; candidate : Cas_ref.node }

(** [install ~store ~candidate ~root] follows the sequence of the reference: the
    destination, the nodes, the packages and the collisions, the closure, the staging
    directories, the root to be and its permissions, then the one rename that replaces
    nothing.

    [store] and [root] are absolute paths. On success the root exists, complete, and the
    staging directories are removed. On failure the root does not exist: the error is the
    failure, then one [install] failure for each staging directory that could not be
    removed. Raises [Invalid_argument] for a relative path. *)
val install :
  store:string -> candidate:Cas_ref.node -> root:string -> (installed, failure list) result

(** {1 Steps}

    The steps that write nothing, for tests that check them without a destination. *)

(** A package of the root: the reference of its node, its payload and its tree. *)
type package = { node : Cas_ref.node; payload : Package_node.package; tree : Cas_ref.tree }

(** [read store candidate] is steps 3 and 4 of the reference: every node is read, decoded and
    checked, then the packages are checked against one another. The packages are in bytewise
    order of labels. The error is the first failure, in the order of the reference. *)
val read :
  Store.store -> Cas_ref.node -> (Package_node.candidate * package list, failure) result
