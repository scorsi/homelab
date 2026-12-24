(** The report of a run ([docs/formats.md], "Report"): its events, their one encoding, a writer
    that appends each event as it happens and a reader for a report that may be cut. *)

(** A location: [SOURCE:LINE:COLUMN], or none. The source is not empty; the line and the
    column count from 1. *)
type place = (string * int * int) option

type step_outcome = Returned | Raised
type frame_kind = Call | Expansion
type limit = Time | Memory | Depth | Grace
type class_ = Pass | Failure | Infrastructure_error | Timeout

(** The fields of an [operation] event after its ordinal. [start] counts the starts of the
    run. *)
type operation =
  | Start of { environment : string }
  | Run of { environment : string; start : int; arguments : string }
      (** the argument vector in its canonical printing *)
  | Read_file of { environment : string; start : int; path : string }
  | Read_bytes of { environment : string; start : int; path : string }
  | End of { environment : string; start : int }
  | Sleep of { milliseconds : int }

(** A range of a stream file. *)
type range = { offset : int; length : int }

(** The fields of a [done] event after its ordinal. *)
type outcome =
  | Started of { start : int }
  | Exited of { status : int; stdout : range; stderr : range }
  | Signaled of { signal : int; stdout : range; stderr : range }
  | Read of { bytes : int }
  | Ok
  | Error of { category : string; message : string }
      (** the category as the language prints the keyword *)
  | Interrupted
  | Lost

type event =
  | Start_of_run of { scenario : string; namespace : string; test : string; backend : string }
  | Refused of string
  | Called
  | Step_begin of string
  | Step_end of string * step_outcome
  | Log of string
  | Operation of int * operation
  | Done of int * outcome
  | Soft_deadline
  | Returned_event
  | Error_event of { category : string; message : string; data : string; place : place }
  | Frame of { kind : frame_kind; label : string; site : place }
  | Frames_omitted of int
  | Cause of { category : string; message : string; data : string; place : place }
  | Causes_omitted of int
  | Limit of limit
  | Lost_event of { environment : string; start : int; diagnostic : string }
  | Defect of string
  | End_of_run of class_

(** The first line of a report, with its line feed. *)
val version_line : string

(** [line ~time event] is the line of the event at that time, in milliseconds, with its line
    feed. A text longer than 4,096 bytes is cut as the format says, and a place by its source,
    so that it keeps its line and its column. Raises [Invalid_argument] for a negative time or
    number, for a text that is not valid UTF-8, for a category that is not a keyword as the
    language prints it, and for a place whose source is empty or whose line or column is
    below 1.

    Every number of an event is an [int]: the largest of the format is [max_int],
    4,611,686,018,427,387,903. The count of the frames and of the causes that a report holds
    is its writer's to bound, not this module's. *)
val line : time:int -> event -> string

(** [print events] is {!version_line} followed by the line of each event with its time. *)
val print : (int * event) list -> string

(** [read bytes] is the events of a report with their times, and whether it is finished: its
    last event is [End_of_run]. Bytes after the last line feed are dropped. The error is the
    message of the reference: [not a test report], [unknown report version V] or
    [line N: MESSAGE]. A text that was cut is read as it was written, with its final [U+2026],
    and a place that was cut with that character at the end of its source. *)
val read : string -> ((int * event) list * bool, string) result

(** {1 Writing a report as it happens} *)

(** A report being written. *)
type writer

(** [create descriptor ~now] writes {!version_line} to a descriptor opened to append, and gives
    a writer whose events take their time from [now], milliseconds on the runner's clock. A
    failure of the system is [Unix.Unix_error]. *)
val create : Unix.file_descr -> now:(unit -> int) -> writer

(** Appends one event with one [write]. A failure of the system is [Unix.Unix_error]. Raises
    [Invalid_argument] after an [End_of_run]. *)
val write : writer -> event -> unit
