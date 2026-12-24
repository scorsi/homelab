(** The result statement ([docs/formats.md], "Result statement"): the file in which a test
    program states its own class.

    Nothing here reads a file or knows a run: it is a function of bytes. *)

(** The classes that a program may state. [unavailable] is not one: it is decided before a run
    exists. *)
type class_ = Pass | Failure | Infrastructure_error | Timeout

(** A statement. [reason] is absent for [Pass]; when present it is not empty, is well-formed
    UTF-8 and holds no control character, a byte from [0x00] to [0x1f] or [0x7f]. *)
type t = { class_ : class_; reason : string option }

(** The most bytes that a statement has: 4,096. *)
val max_length : int

(** The name of a class as a statement writes it: [pass], [failure], [infrastructure-error],
    [timeout]. *)
val class_name : class_ -> string

(** The exit status of a program that states the class: [0] for [Pass], [1] for the others. *)
val exit_status : class_ -> int

(** [parse bytes] is the statement that the bytes are, or the message of the first check of
    the reference that fails, in its order:

    - [longer than 4096 bytes];
    - [not a test statement];
    - [unknown statement version V];
    - [missing class];
    - [truncated];
    - [unknown class];
    - [unexpected line];
    - [reason of a pass];
    - [empty reason];
    - [invalid UTF-8 in reason];
    - [control character in reason];
    - [trailing bytes].

    It reads the bytes that it is given, whatever their count: the caller reads at most
    {!max_length} and one byte of a file. *)
val parse : string -> (t, string) result

(** [print statement] is the bytes of the statement. [parse (print s)] is [Ok s], and
    [print s] is [b] whenever [parse b] is [Ok s].

    Raises [Invalid_argument] for a value that is no statement: a reason with [Pass], a reason
    that is empty, is not well-formed UTF-8 or holds a control character, or a statement of more
    than {!max_length} bytes. *)
val print : t -> string
