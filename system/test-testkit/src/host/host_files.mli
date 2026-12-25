(* The exact listing of the files of a directory. *)

type kind = File | Directory | Link of string | Fifo | Socket | Device

type entry = {
  path : string;  (* relative to the directory that was listed *)
  kind : kind;
  mode : int;  (* the permission bits, with set-user-ID, set-group-ID and sticky *)
  size : int;
}

(* Everything under a directory, at any depth, without itself, in the bytewise order of the paths.
   No link is followed. Every error is raised, that of a directory that cannot be read and that of
   an entry which goes away meanwhile included: a listing is whole or is none. *)
val list : string -> entry list

(* The paths, with a "/" after that of a directory. *)
val paths : entry list -> string list

type difference = { missing : string list; extra : string list }

(* What was expected and is not there, and what is there and was not expected; both empty when the
   listing is exact. The order of the two lists does not matter. *)
val difference : expected:string list -> seen:string list -> difference
