/* The calls of Linux that the harness needs and that OCaml's library lacks: the monotonic clock,
   the descriptors of processes and the reaper. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define CAML_INTERNALS  /* the numbers of the signals of the module Sys */
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>

/* The clock. */

value hlab_host_clock_now(value unit)
{
  struct timespec now;
  (void)unit;
  if (clock_gettime(CLOCK_MONOTONIC, &now) != 0)
    caml_uerror("clock_gettime", Nothing);
  return Val_long(now.tv_sec * 1000000000L + now.tv_nsec);
}

/* Returns false when a signal ended the sleep early. */
value hlab_host_clock_sleep_until(value instant)
{
  long at = Long_val(instant);
  struct timespec until = { at / 1000000000L, at % 1000000000L };
  caml_enter_blocking_section();
  int error = clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &until, NULL);
  caml_leave_blocking_section();
  if (error != 0 && error != EINTR)
    caml_unix_error(error, "clock_nanosleep", Nothing);
  return Val_bool(error == 0);
}

/* Descriptors of processes. */

/* The kernel makes the descriptor close-on-exec. */
value hlab_host_pidfd_open(value pid)
{
  long fd = syscall(SYS_pidfd_open, Int_val(pid), 0);
  if (fd < 0)
    caml_uerror("pidfd_open", Nothing);
  return Val_int(fd);
}

value hlab_host_pidfd_send_signal(value fd, value signal)
{
  if (syscall(SYS_pidfd_send_signal, Int_val(fd), caml_convert_signal_number(Int_val(signal)),
              NULL, 0) != 0)
    caml_uerror("pidfd_send_signal", Nothing);
  return Val_unit;
}

/* The reaper: a process that is the child subreaper of everything that it starts. It is C from
   its fork to its end, since it must run nothing of OCaml's runtime. */

#ifndef CLOSE_RANGE_CLOEXEC
#define CLOSE_RANGE_CLOEXEC (1U << 2)
#endif

/* What the reaper sends. The values are those of Host_reaper.receive. */
enum { NOTHING, CLOSED, STARTED, EXITED, SIGNALED };

struct message {
  int32_t kind;
  int32_t value;
  int64_t at;
};

/* What a process that could not start says of it: the call, by its place in Host_reaper.steps. */
enum { STEP_SUBREAPER, STEP_SIGNALFD, STEP_FORK, STEP_PDEATHSIG, STEP_SETPGID, STEP_DUP,
       STEP_CHDIR, STEP_CLOSE_RANGE, STEP_EXECVE };

struct failure {
  int32_t step;
  int32_t error;
};

struct request {
  const char *program;
  char **arguments;
  char **environment;
  const char *directory;
  int streams[3];
  sigset_t ignored;
};

static _Noreturn void fail(int fd, int step)
{
  struct failure failure = { step, errno };
  /* A pipe that is empty takes these bytes whole. */
  ssize_t written = write(fd, &failure, sizeof failure);
  (void)written;
  _exit(127);
}

static int64_t clock_now(void)
{
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return now.tv_sec * INT64_C(1000000000) + now.tv_nsec;
}

static void send_message(int fd, int kind, int value)
{
  struct message message = { kind, value, clock_now() };
  /* The harness may have ended: the reaper then reads the end of the socket. */
  send(fd, &message, sizeof message, MSG_NOSIGNAL);
}

static _Noreturn void run_command(const struct request *request, pid_t reaper, int failure)
{
  int copies[3];
  /* The command does not outlive the reaper, which does not outlive the harness. */
  if (prctl(PR_SET_PDEATHSIG, SIGKILL) != 0)
    fail(failure, STEP_PDEATHSIG);
  if (getppid() != reaper)
    _exit(127);
  /* A signal that the command sends to its group reaches neither the reaper nor the harness. */
  if (setpgid(0, 0) != 0)
    fail(failure, STEP_SETPGID);
  for (int i = 0; i < 3; i++) {
    copies[i] = fcntl(request->streams[i], F_DUPFD_CLOEXEC, 3);
    if (copies[i] < 0)
      fail(failure, STEP_DUP);
  }
  for (int i = 0; i < 3; i++)
    if (dup2(copies[i], i) < 0)
      fail(failure, STEP_DUP);
  if (chdir(request->directory) != 0)
    fail(failure, STEP_CHDIR);
  if (syscall(SYS_close_range, 3U, ~0U, CLOSE_RANGE_CLOEXEC) != 0)
    fail(failure, STEP_CLOSE_RANGE);
  for (int number = 1; number < NSIG; number++) {
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_handler = sigismember(&request->ignored, number) == 1 ? SIG_IGN : SIG_DFL;
    /* SIGKILL, SIGSTOP and the two that the C library keeps have no action to set. */
    sigaction(number, &action, NULL);
  }
  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, NULL);
  execve(request->program, request->arguments, request->environment);
  fail(failure, STEP_EXECVE);
}

/* Every signal is blocked here: the end of the harness reaches the reaper by the socket. */
static _Noreturn void run_reaper(const struct request *request, int control, int failure)
{
  sigset_t child;
  pid_t self = getpid();
  /* An ignored SIGCHLD would have the kernel collect the children. */
  signal(SIGCHLD, SIG_DFL);
  if (prctl(PR_SET_CHILD_SUBREAPER, 1) != 0)
    fail(failure, STEP_SUBREAPER);
  sigemptyset(&child);
  sigaddset(&child, SIGCHLD);
  int ended = signalfd(-1, &child, SFD_CLOEXEC | SFD_NONBLOCK);
  if (ended < 0)
    fail(failure, STEP_SIGNALFD);
  pid_t command = fork();
  if (command < 0)
    fail(failure, STEP_FORK);
  if (command == 0)
    run_command(request, self, failure);

  /* Hold nothing of the harness: a pipe of the command must end when the command's side does. */
  unsigned low = control < ended ? control : ended, high = control < ended ? ended : control;
  if (low > 0)
    syscall(SYS_close_range, 0U, low - 1, 0);
  if (high > low + 1)
    syscall(SYS_close_range, low + 1, high - 1, 0);
  syscall(SYS_close_range, high + 1, ~0U, 0);

  /* Nothing is collected before the harness has read the start time of the command: its number
     cannot be given again until then. */
  char go;
  send_message(control, STARTED, command);
  if (recv(control, &go, 1, 0) != 1)
    _exit(0);
  for (;;) {
    pid_t pid;
    int status;
    while ((pid = waitpid(-1, &status, WNOHANG)) > 0)
      if (pid == command) {
        if (WIFEXITED(status))
          send_message(control, EXITED, WEXITSTATUS(status));
        else
          send_message(control, SIGNALED, WTERMSIG(status));
      }
    struct pollfd watched[2] = { { control, POLLIN, 0 }, { ended, POLLIN, 0 } };
    if (poll(watched, 2, -1) < 0)
      continue;
    if (watched[0].revents != 0)
      _exit(0);
    struct signalfd_siginfo information;
    while (read(ended, &information, sizeof information) > 0)
      ;
  }
}

/* The strings stay in OCaml's heap: nothing allocates there until the fork, and the child has a
   copy of all of it. */
static char **strings(value array)
{
  mlsize_t count = Wosize_val(array);
  char **result = malloc((count + 1) * sizeof *result);
  if (result == NULL)
    caml_unix_error(ENOMEM, "malloc", Nothing);
  for (mlsize_t i = 0; i < count; i++)
    result[i] = (char *)(uintptr_t)String_val(Field(array, i));
  result[count] = NULL;
  return result;
}

/* (program, arguments, environment, directory, (stdin, stdout, stderr), ignored signals) to
   (the number of the reaper, the socket, the pipe of a failure to start) */
value hlab_host_reaper_start(value asked)
{
  CAMLparam1(asked);
  CAMLlocal1(result);
  struct request request;
  int control[2], failure[2];
  sigset_t every, before;

  sigemptyset(&request.ignored);
  for (value list = Field(asked, 5); Is_block(list); list = Field(list, 1))
    sigaddset(&request.ignored, caml_convert_signal_number(Int_val(Field(list, 0))));
  for (int i = 0; i < 3; i++)
    request.streams[i] = Int_val(Field(Field(asked, 4), i));

  if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, control) != 0)
    caml_uerror("socketpair", Nothing);
  if (pipe2(failure, O_CLOEXEC) != 0) {
    int error = errno;
    close(control[0]);
    close(control[1]);
    caml_unix_error(error, "pipe2", Nothing);
  }
  request.program = String_val(Field(asked, 0));
  request.arguments = strings(Field(asked, 1));
  request.environment = strings(Field(asked, 2));
  request.directory = String_val(Field(asked, 3));

  sigfillset(&every);
  pthread_sigmask(SIG_SETMASK, &every, &before);
  pid_t reaper = fork();
  int error = errno;
  if (reaper == 0) {
    close(control[0]);
    close(failure[0]);
    run_reaper(&request, control[1], failure[1]);
  }
  pthread_sigmask(SIG_SETMASK, &before, NULL);
  free(request.arguments);
  free(request.environment);
  close(control[1]);
  close(failure[1]);
  if (reaper < 0) {
    close(control[0]);
    close(failure[0]);
    caml_unix_error(error, "fork", Nothing);
  }
  result = caml_alloc_tuple(3);
  Store_field(result, 0, Val_int(reaper));
  Store_field(result, 1, Val_int(control[0]));
  Store_field(result, 2, Val_int(failure[0]));
  CAMLreturn(result);
}

/* Wait at most that many milliseconds for a message; -1 waits for one without end. A signal ends
   the wait with NOTHING. */
value hlab_host_reaper_receive(value control, value timeout)
{
  CAMLparam0();
  CAMLlocal1(result);
  struct message message = { NOTHING, 0, 0 };
  struct pollfd watched = { Int_val(control), POLLIN, 0 };
  int wait = Int_val(timeout);
  caml_enter_blocking_section();
  int ready = poll(&watched, 1, wait);
  int error = errno;
  if (ready > 0 && recv(watched.fd, &message, sizeof message, 0) != (ssize_t)sizeof message)
    message.kind = CLOSED;
  caml_leave_blocking_section();
  if (ready < 0 && error != EINTR)
    caml_unix_error(error, "poll", Nothing);
  if (message.kind == SIGNALED)
    message.value = caml_rev_convert_signal_number(message.value);
  result = caml_alloc_tuple(3);
  Store_field(result, 0, Val_int(message.kind));
  Store_field(result, 1, Val_int(message.value));
  Store_field(result, 2, Val_long(message.at));
  CAMLreturn(result);
}

/* Let the reaper collect from now on. */
value hlab_host_reaper_go(value control)
{
  if (send(Int_val(control), "", 1, MSG_NOSIGNAL) != 1)
    caml_uerror("send", Nothing);
  return Val_unit;
}

value hlab_host_error_of_code(value code)
{
  return caml_unix_error_of_code(Int_val(code));
}
