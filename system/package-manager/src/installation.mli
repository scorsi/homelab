(** The installation of a candidate from a store ([docs/installation.md]).

    It reads one store, which it never writes, and creates one directory. It evaluates
    nothing and starts no process.

    {b Memory.} [Out_of_memory] never leaves {!install} or {!read}: at every step it is the
    failure [system], [out of memory], and {!install} then attempts to remove its staging
    directories as after any other failure. An allocation failure that the store reports is a failure
    [store], with the store's message. Nothing more is promised: some allocation failures end
    the process at once, inside the store ([hlab-cas.h], CONTENT-ADDRESSED-STORE-ADR-0003) or
    in the OCaml runtime, which raises no exception when a minor collection finds no memory.
    There is then no result, and the staging directories may remain, as after a kill. *)

(** One line of standard error: [error CODE MESSAGE]. [code] is [install], [node], [store] or
    [store-corrupt], or [system] for [Out_of_memory] and for a defect of this program that is
    met while the staging directories exist. *)
type failure = { code : string; message : string }

(** What was installed: the node of each package of the root, in bytewise order of labels,
    and the candidate. *)
type installed = { packages : (string * Cas_ref.node) list; candidate : Cas_ref.node }

(** [install ~store ~candidate ~root] follows the sequence of the reference: the
    destination, the nodes, the packages, the trees, the collisions, the staging directories,
    the root to be and its permissions, then the one rename that replaces nothing. Every node
    and every tree is read through the store before anything is written; no step calls
    [Store.closure].

    [store] and [root] are absolute paths. On success the root exists, complete, and the
    staging directories are removed. On failure the root does not exist: the error is the
    failure, then one [install] failure for each staging directory that could not be
    removed. A process that is killed may leave its staging directories. Raises
    [Invalid_argument] for a relative path. *)
val install :
  store:string -> candidate:Cas_ref.node -> root:string -> (installed, failure list) result

(** {1 Steps}

    The steps that write nothing, for tests that check them without a destination. *)

(** A file of a package tree, as the walk of the tree in the store found it: its tree path,
    whether its entry is an executable file, and the reference of its blob, which the walk does
    not open. *)
type file = { path : string; executable : bool; blob : Cas_ref.blob }

(** A package of the root: the reference of its node, its payload, its tree and the files of
    that tree, in the order of the walk of the reference ("The walk"): depth first, the entries
    of each directory in bytewise order of names. This is not the bytewise order of the
    paths. *)
type package = {
  node : Cas_ref.node;
  payload : Package_node.package;
  tree : Cas_ref.tree;
  files : file list;
}

(** [read store candidate] is steps 3 to 6 of the reference, which write nothing: every node is
    read, decoded and checked; each label has one node; each package tree is walked with
    [Store.read_tree], up to [Package_node.max_entries] entries, and its node is checked
    against it, the packages in bytewise order of labels; then the files of the packages are
    checked for collisions. The packages are in bytewise order of labels. The error is the first
    failure, in the order of the reference. *)
val read :
  Store.store -> Cas_ref.node -> (Package_node.candidate * package list, failure) result
