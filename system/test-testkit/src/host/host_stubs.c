/* The calls of Linux that the harness needs and that OCaml's library lacks: the monotonic clock
   and the descriptors of processes. */
#define _GNU_SOURCE
#include <errno.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define CAML_INTERNALS  /* the numbers of the signals of the module Sys */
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
