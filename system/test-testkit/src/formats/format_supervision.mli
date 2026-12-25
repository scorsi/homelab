(* The supervision record: test-engine/docs/formats.md, "Supervision record". *)

type record = {
  boot : string;  (* the 36 bytes of the boot identifier *)
  holder : int;
  supervisor : int;
  start : string;  (* field 22 of /proc/PID/stat, as its digits *)
  (* The N of "pid:[N]", "user:[N]" and "ipc:[N]". The start time and the three numbers are at
     most 20 digits, kept and compared as digits: the largest integer does not bind them. *)
  pid_namespace : string;
  user_namespace : string;
  ipc_namespace : string;
}

type t =
  | Record of record
  | Other_version of string  (* the digits of the version of the first line *)
  | No_record

val read : string -> t
