(* The mounts that the harness sees, from /proc/self/mountinfo. Those of another mount namespace
   are not there: they last as long as it does (Host_namespaces). *)

type t = {
  line : string;  (* the whole line: what a comparison before and after compares *)
  device : string;  (* MAJOR:MINOR *)
  root : string;  (* the path, within its filesystem, of what is mounted *)
  point : string;
  filesystem : string;  (* its type: "nsfs" for a mount that holds a namespace *)
}

(* Every mount, in the order of the kernel. *)
val all : unit -> t list

(* The mounts whose mount point lies under the directory or is it, and those of what lies under it
   or is it, wherever they are mounted. The directory must exist. *)
val under : string -> t list -> t list

(* The mounts that hold a namespace. *)
val namespaces : t list -> t list

type difference = { added : t list; removed : t list }

(* By their whole lines. *)
val difference : before:t list -> after:t list -> difference
