(* The report of a run: test-runner/docs/formats.md, "Report". *)

type place = { source : string; line : int; column : int }

type operation =
  | Start of { environment : string }
  | Run of { environment : string; start : int; argv : string }
  | Read_file of { environment : string; start : int; path : string }
  | Read_bytes of { environment : string; start : int; path : string }
  | End_environment of { environment : string; start : int }
  | Sleep of { milliseconds : int }

(* The ranges of one command in the two stream files of its environment. *)
type streams = {
  stdout_offset : int;
  stdout_length : int;
  stderr_offset : int;
  stderr_length : int;
}

type outcome =
  | Started of { start : int }
  | Exited of { status : int; streams : streams }
  | Signaled of { signal : int; streams : streams }
  | Ok_bytes of int  (* "ok NUMBER": of a read-file or a read-bytes *)
  | Ok_empty  (* "ok": of an end or a sleep *)
  | Failed of { category : string; message : string }  (* "error"; the keyword as written *)
  | Interrupted
  | Lost_operation

type ending = Returned_step | Raised_step
type frame_kind = Call | Expansion
type limit = Time | Memory | Depth | Grace

type error = { category : string; message : string; data : string; place : place option }

type body =
  | Start_run of { scenario : string; namespace : string; test : string; backend : string }
  | Refused of string
  | Called
  | Step_begin of string
  | Step_end of { name : string; ending : ending }
  | Log of string
  | Operation of { ordinal : int; operation : operation }
  | Done of { ordinal : int; outcome : outcome }
  | Soft_deadline
  | Returned
  | Error_ of error
  | Frame of { kind : frame_kind; label : string; site : place option }
  | Frames_omitted of int
  | Cause of error
  | Causes_omitted of int
  | Limit of limit
  | Lost of { environment : string; start : int; diagnostic : string }
  | Defect of string
  | End of Format_statement.class_

(* [name] is the word of the line: "step-begin", "done". *)
type event = { time : int; name : string; body : body }

type t = { events : event list; finished : bool }

(* The report, or the message of "Reading a report". Each line is judged alone. *)
val read : string -> (t, string) result
