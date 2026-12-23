#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <errno.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

/* Unix.waitpid uses the runtime's portable Sys signal numbers. */
#define CAML_INTERNALS
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>
#undef CAML_INTERNALS

CAMLprim value hp_monotonic_time(value unit) {
    (void)unit;
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) < 0) caml_uerror("clock_gettime", Nothing);
    return caml_copy_double((double)now.tv_sec + (double)now.tv_nsec / 1e9);
}

CAMLprim value hp_open_regular(value path) {
    /* O_NONBLOCK: a FIFO is refused, not waited for. */
    int fd = open(String_val(path), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) caml_uerror("open", path);
    struct stat st;
    int error = fstat(fd, &st) < 0 ? errno : !S_ISREG(st.st_mode) ? EINVAL : 0;
    if (error) {
        close(fd);
        errno = error;
        caml_uerror("open", path);
    }
    return Val_int(fd);
}

CAMLprim value hp_rename_new(value source, value target) {
    if (syscall(SYS_renameat2, AT_FDCWD, String_val(source), AT_FDCWD, String_val(target),
                RENAME_NOREPLACE) < 0)
        caml_uerror("renameat2", target);
    return Val_unit;
}

CAMLprim value hp_signal_number(value signal) {
    return Val_int(caml_convert_signal_number(Int_val(signal)));
}
