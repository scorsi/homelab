/* What the tracer's engine asks of Linux: a child started under ptrace, the wait for stops and
   ends, and the requests on a stopped process. A failure is OCaml's [Failure] with the name of
   the call, but ESRCH on a request: the process was killed where it was stopped, and its end is
   told by the wait. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/signalfd.h>
#include <sys/syscall.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <linux/audit.h>

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

/* One trace at a time: what [begin] changed of the calling process, for [finish] and for the
   traced child. */
static sigset_t caller_mask;
static struct sigaction caller_action;
static int child_signals = -1;

static void fail(const char *call, int error)
{
  caml_failwith_value(caml_alloc_sprintf("%s: %s", call, strerror(error)));
}

/* SIGCHLD is read from a descriptor, so that one poll waits for processes, commands and time.
   It must not be ignored: the kernel then tells nothing of a stop. */
value hlab_trace_begin(value unit)
{
  struct sigaction action = { .sa_handler = SIG_DFL };
  sigset_t mask;
  (void)unit;
  sigemptyset(&mask);
  sigaddset(&mask, SIGCHLD);
  child_signals = signalfd(-1, &mask, SFD_CLOEXEC | SFD_NONBLOCK);
  if (child_signals < 0)
    fail("signalfd", errno);
  sigaction(SIGCHLD, &action, &caller_action);
  sigprocmask(SIG_BLOCK, &mask, &caller_mask);
  return Val_unit;
}

value hlab_trace_finish(value unit)
{
  (void)unit;
  sigprocmask(SIG_SETMASK, &caller_mask, NULL);
  sigaction(SIGCHLD, &caller_action, NULL);
  close(child_signals);
  return Val_unit;
}

static void run_child(int go, int null_input, const char *program, char **arguments)
{
  char byte;
  if (null_input) {
    int null = open("/dev/null", O_RDONLY | O_CLOEXEC);
    if (null < 0 || (null > 0 ? dup2(null, 0) : fcntl(null, F_SETFD, 0)) < 0)
      _exit(127);
  }
  sigaction(SIGCHLD, &caller_action, NULL);
  sigprocmask(SIG_SETMASK, &caller_mask, NULL);
  /* No byte: the tracer ended before it traced. */
  if (TEMP_FAILURE_RETRY(read(go, &byte, 1)) == 1)
    execve(program, arguments, environ);
  _exit(127);
}

/* Attaches to the child, which waits for a byte, and leaves it stopped with the byte written.
   0, or the error of the call named in [call]. */
static int attach(pid_t child, int go, const char **call)
{
  const long options = PTRACE_O_TRACESYSGOOD | PTRACE_O_TRACEFORK | PTRACE_O_TRACEVFORK
    | PTRACE_O_TRACECLONE | PTRACE_O_TRACEEXEC | PTRACE_O_EXITKILL;
  int status;
  *call = "ptrace: seize";
  if (ptrace(PTRACE_SEIZE, child, 0, options) != 0)
    return errno;
  *call = "ptrace: interrupt";
  if (ptrace(PTRACE_INTERRUPT, child, 0, 0) != 0)
    return errno;
  *call = "waitpid";
  if (TEMP_FAILURE_RETRY(waitpid(child, &status, __WALL)) < 0)
    return errno;
  if (!WIFSTOPPED(status)) {
    *call = "the child ended before it was traced";
    return ECHILD;
  }
  *call = "write";
  return write(go, "!", 1) == 1 ? 0 : errno;
}

/* The child, stopped before its [execve]; it closes both ends of the pipe there. */
value hlab_trace_start(value program, value arguments, value null_input)
{
  mlsize_t count = Wosize_val(arguments);
  const char *call = "pipe2";
  int go[2], error = 0;
  pid_t child = -1;
  if (pipe2(go, O_CLOEXEC) != 0)
    fail(call, errno);
  char *path = caml_stat_strdup(String_val(program));
  char **copy = caml_stat_alloc((count + 1) * sizeof *copy);
  for (mlsize_t i = 0; i < count; i++)
    copy[i] = caml_stat_strdup(String_val(Field(arguments, i)));
  copy[count] = NULL;
  call = "fork";
  child = fork();
  if (child == 0) {
    close(go[1]);
    run_child(go[0], Bool_val(null_input), path, copy);
  }
  if (child < 0)
    error = errno;
  close(go[0]);
  if (child > 0) {
    error = attach(child, go[1], &call);
    if (error != 0) {
      kill(child, SIGKILL);
      while (waitpid(child, NULL, __WALL) == child)
        ;
    }
  }
  close(go[1]);
  for (mlsize_t i = 0; i < count; i++)
    caml_stat_free(copy[i]);
  caml_stat_free(copy);
  caml_stat_free(path);
  if (error != 0)
    fail(call, error);
  return Val_int(child);
}

/* One change of a process, without waiting: (process, code, status), all 0 for none. [process]
   is 0 for any. [ends] asks for ends beside the stops, which ptrace always gives; [consume] is
   false to look only. */
value hlab_trace_wait(value process, value ends, value consume)
{
  CAMLparam3(process, ends, consume);
  CAMLlocal1(result);
  siginfo_t info;
  int options = __WALL | WNOHANG | (Bool_val(ends) ? WEXITED : WSTOPPED)
    | (Bool_val(consume) ? 0 : WNOWAIT);
  memset(&info, 0, sizeof info);
  if (waitid(Int_val(process) == 0 ? P_ALL : P_PID, (id_t)Int_val(process), &info, options) != 0) {
    if (errno != ECHILD)
      fail("waitid", errno);
    info.si_pid = 0;
  }
  result = caml_alloc_tuple(3);
  Store_field(result, 0, Val_int(info.si_pid));
  Store_field(result, 1, Val_int(info.si_pid == 0 ? 0 : info.si_code));
  Store_field(result, 2, Val_int(info.si_pid == 0 ? 0 : info.si_status));
  CAMLreturn(result);
}

/* Until a process changed, [control] (-1 for none) can be read, or the milliseconds passed (-1
   for no bound): whether [control] can be read, at its end included. */
value hlab_trace_poll(value control, value milliseconds)
{
  struct pollfd watched[2] = {
    { .fd = child_signals, .events = POLLIN }, { .fd = Int_val(control), .events = POLLIN } };
  long bound = Long_val(milliseconds);
  struct signalfd_siginfo told;
  if (poll(watched, 2, bound > INT_MAX ? INT_MAX : (int)bound) < 0 && errno != EINTR)
    fail("poll", errno);
  while (read(child_signals, &told, sizeof told) > 0)
    ;
  return Val_bool(watched[1].revents != 0);
}

value hlab_trace_clock(value unit)
{
  struct timespec now;
  (void)unit;
  if (clock_gettime(CLOCK_MONOTONIC, &now) != 0)
    fail("clock_gettime", errno);
  return Val_long(now.tv_sec * 1000 + now.tv_nsec / 1000000);
}

static long request(enum __ptrace_request what, pid_t process, uintptr_t address, uintptr_t data)
{
  long result = ptrace(what, process, address, data);
  if (result == -1 && errno != ESRCH)
    fail("ptrace", errno);
  return result;
}

/* Lets a stopped process go to its next stop, with a signal or 0. */
value hlab_trace_resume(value process, value signal)
{
  request(PTRACE_SYSCALL, Int_val(process), 0, (uintptr_t)Int_val(signal));
  return Val_unit;
}

/* Leaves a process stopped by a signal so, until a signal continues it. */
value hlab_trace_listen(value process)
{
  request(PTRACE_LISTEN, Int_val(process), 0, 0);
  return Val_unit;
}

/* The number that an event carries; 0 when the process was killed. */
value hlab_trace_message(value process)
{
  unsigned long message = 0;
  request(PTRACE_GETEVENTMSG, Int_val(process), 0, (uintptr_t)&message);
  return Val_long(message);
}

value hlab_trace_signal(value process, value signal)
{
  if (syscall(SYS_tkill, Int_val(process), Int_val(signal)) != 0 && errno != ESRCH)
    fail("tkill", errno);
  return Val_unit;
}

/* The constructors of [stop] in engine.ml: Other | Entry of int * int64 array | Exit of int64. */
value hlab_trace_stop(value process)
{
  CAMLparam1(process);
  CAMLlocal3(result, arguments, number);
  struct __ptrace_syscall_info info;
  memset(&info, 0, sizeof info);
  if (request(PTRACE_GET_SYSCALL_INFO, Int_val(process), sizeof info, (uintptr_t)&info) == -1)
    CAMLreturn(Val_int(0));
  if (info.op != PTRACE_SYSCALL_INFO_ENTRY && info.op != PTRACE_SYSCALL_INFO_EXIT)
    CAMLreturn(Val_int(0));
  if (info.arch != AUDIT_ARCH_X86_64)
    caml_failwith("a process made a call of another architecture than x86-64");
  if (info.op == PTRACE_SYSCALL_INFO_ENTRY) {
    arguments = caml_alloc(6, 0);
    for (int i = 0; i < 6; i++) {
      number = caml_copy_int64((int64_t)info.entry.args[i]);
      Store_field(arguments, i, number);
    }
    result = caml_alloc(2, 0);
    Store_field(result, 0, Val_long((int64_t)info.entry.nr));
    Store_field(result, 1, arguments);
  } else {
    number = caml_copy_int64(info.exit.rval);
    result = caml_alloc(1, 1);
    Store_field(result, 0, number);
  }
  CAMLreturn(result);
}

static void set(pid_t process, size_t offset, int64_t content)
{
  request(PTRACE_POKEUSER, process, offset, (uintptr_t)content);
}

/* At the entry of a call: makes it another, with its first argument; -1 is no call. */
value hlab_trace_replace(value process, value number, value argument)
{
  if (Long_val(number) >= 0)
    set(Int_val(process), offsetof(struct user_regs_struct, rdi), Long_val(argument));
  set(Int_val(process), offsetof(struct user_regs_struct, orig_rax), Long_val(number));
  return Val_unit;
}

/* At the return of a call: what it returns. */
value hlab_trace_return(value process, value result)
{
  set(Int_val(process), offsetof(struct user_regs_struct, rax), Int64_val(result));
  return Val_unit;
}

/* The bytes at an address of a stopped process: at most [length], ended before the first byte 0
   when [text], and before the first that cannot be read; None when that is the first of all. */
value hlab_trace_memory(value process, value address, value length, value text)
{
  CAMLparam4(process, address, length, text);
  CAMLlocal1(bytes);
  uint64_t at = (uint64_t)Int64_val(address);
  size_t wanted = Long_val(length), count = 0;
  int readable = 1, ended = 0;
  char *buffer = caml_stat_alloc(wanted + sizeof(long));
  while (count < wanted && readable && !ended) {
    /* An aligned word lies in one page: it can be read whole or not at all. */
    size_t skipped = (at + count) % sizeof(long);
    errno = 0;
    long word = ptrace(PTRACE_PEEKDATA, Int_val(process), at + count - skipped, 0);
    if (errno != 0) {
      readable = 0;
    } else {
      size_t got = sizeof word - skipped;
      memcpy(buffer + count, (char *)&word + skipped, got);
      const char *zero = Bool_val(text) ? memchr(buffer + count, 0, got) : NULL;
      ended = zero != NULL;
      count = ended ? (size_t)(zero - buffer) : count + got;
    }
  }
  if (!readable && count == 0) {
    caml_stat_free(buffer);
    CAMLreturn(Val_none);
  }
  bytes = caml_alloc_initialized_string(count < wanted ? count : wanted, buffer);
  caml_stat_free(buffer);
  CAMLreturn(caml_alloc_some(bytes));
}

/* A whole line in one write; what the system left of it in others. */
value hlab_trace_write(value descriptor, value line)
{
  const char *bytes = String_val(line);
  size_t length = caml_string_length(line);
  while (length > 0) {
    ssize_t written = write(Int_val(descriptor), bytes, length);
    if (written < 0 && errno != EINTR)
      fail("write", errno);
    if (written > 0) {
      bytes += written;
      length -= (size_t)written;
    }
  }
  return Val_unit;
}
