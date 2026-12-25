(* Copy a directory, whose [source] is only read, to [destination], at which nothing exists:
   directories, regular files with their bytes, links as they are; each with its permission bits,
   whatever the mask. Anything else in it is an error. A copy that fails is left where it is. *)
val copy : source:string -> destination:string -> unit
