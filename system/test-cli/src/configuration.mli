(** The file of the configuration of the test command ([docs/cli.md], "Configuration"). *)

(** [read file] is what the file states, the [namespace-project], [capability] and [hidden-path]
    lines in their order. The error is the text of a [config] error, without its code: the first
    that applies of those that the file alone shows. *)
val read : string -> (Test_configuration.t, string) result
