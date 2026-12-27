(* The tracer (docs/tracer.md): a command run with the system calls of all its processes
   recorded, and some of them made to fail, wait or end. *)

(* Runs [program] with [arguments], those after its name, and writes the trace to [output],
   which must not exist. The status is the one that the tracer exits with: that of the root,
   128 plus the number of the signal that ended it, or 125 with [tracer: ] and what failed on
   standard error.

   - [calls]: the calls that are recorded; [None] for every call.
   - [bytes]: what is recorded of a buffer, 0 to 65,536.
   - [rules]: in the order in which two of one call are applied.
   - [control]: where the commands of "Holding" are read; it is not closed. With one, the root
     has /dev/null as its standard input; without one, a rule may not hold.

   A request that is wrong in itself (a call, an error or a signal that does not exist, a number
   out of its bounds, a label given twice) raises [Invalid_argument] with what is wrong, before
   anything is made.

   It may be called by any process that has one thread, one call at a time, and it takes the end
   of no other child of the caller, but one that clone made to end with another signal than
   SIGCHLD. When it returns, no process that it traced is left, and the signals of the caller are
   as they were. The processes are also killed, by the kernel, when the caller ends in any
   way. *)
val run :
  output:string ->
  calls:string list option ->
  bytes:int ->
  rules:Reader.rule list ->
  control:Unix.file_descr option ->
  program:string ->
  arguments:string list ->
  int

(* Like [run], omitting the entries and returns of read-only openings. Rules still apply.
   An [openat2] whose flags cannot be decoded is still recorded if selected by [calls]. *)
val run_writing_opens :
  output:string ->
  calls:string list option ->
  bytes:int ->
  rules:Reader.rule list ->
  control:Unix.file_descr option ->
  program:string ->
  arguments:string list ->
  int
