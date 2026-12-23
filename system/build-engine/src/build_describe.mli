(** What the binary registers, as data of the language: the first lines of
    [hlab-build describe], specified in build-cli's [docs/cli.md]. *)

(** The map of a rule of the registry, which the backend registers: its name,
    implementation identity and toolchain, and a map for each field of its
    schema, in bytewise order of names. Raises [Invalid_argument] for an
    unknown rule. *)
val rule : Declaration.registry -> Rule.t -> string -> Sexp_value.t

(** The description of [build.native], then that of each registered rule in
    bytewise order of names, each printed canonically on one line without its
    line feed. The arguments are those that {!Rule.register} returns. *)
val lines : Declaration.registry -> Rule.t Common.Map.t -> string list
