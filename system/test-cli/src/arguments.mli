(** The command line of the test command ([docs/cli.md]). Every error is the text of a [usage]
    error, without its code. *)

(** The configuration, an absolute path, and the labels in the order given: none asks for every
    scenario that is asked with the workspace. *)
type t = { config : string; labels : string list }

(** [parse arguments] reads the arguments that follow the name of the program. It looks at no
    file. *)
val parse : string list -> (t, string) result
