#define _GNU_SOURCE
#include <sys/syscall.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>

CAMLprim value tracing_pidfd_open(value pid)
{
    long fd = syscall(SYS_pidfd_open, Int_val(pid), 0);
    if (fd == -1)
        caml_uerror("pidfd_open", Nothing);
    return Val_int(fd);
}

static value send_signal(value fd, int signal)
{
    if (syscall(SYS_pidfd_send_signal, Int_val(fd), signal, NULL, 0) == -1)
        caml_uerror("pidfd_send_signal", Nothing);
    return Val_unit;
}

CAMLprim value tracing_pidfd_kill(value fd)
{
    return send_signal(fd, SIGKILL);
}

CAMLprim value tracing_pidfd_interrupt(value fd)
{
    return send_signal(fd, SIGUSR1);
}

CAMLprim value tracing_monotonic(value unit)
{
    (void)unit;
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) == -1)
        caml_uerror("clock_gettime", Nothing);
    return caml_copy_double((double)now.tv_sec + (double)now.tv_nsec / 1000000000);
}
