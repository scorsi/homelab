(** The command line of the test command ([docs/cli.md]). Every error is the text of a [usage]
    error, without its code. *)

(** A request: the value of each option as it was given, and the labels in the order given. *)
type t = {
  config : string;
  request : Test_plan.request;
  places : Test_request.places;
  labels : string list;
}

(** [parse arguments] reads the arguments that follow the name of the program. It looks at no
    file. *)
val parse : string list -> (t, string) result

(** [check_places request] checks that [--work], [--passes] and [--out] lie outside the paths that
    they must be outside of ([docs/cli.md], "The paths of a request"), on paths whose symbolic
    links are followed. *)
val check_places : t -> (unit, string) result
