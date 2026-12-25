(* The supervision record: test-engine/docs/formats.md, "Supervision record". *)

type record = {
  boot : string;  (* the 36 bytes of the boot identifier *)
  holder : int;
  supervisor : int;
  start : int;  (* field 22 of /proc/PID/stat *)
  (* The N of "pid:[N]", "user:[N]" and "ipc:[N]", as its digits: they name, they do not
     count, and 20 digits pass an OCaml int. *)
  pid_namespace : string;
  user_namespace : string;
  ipc_namespace : string;
}

type t =
  | Record of record
  | Other_version of string  (* the digits of the version of the first line *)
  | No_record

val read : string -> t
