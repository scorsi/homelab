#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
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

CAMLprim value dn_monotonic_time(value unit) {
    (void)unit;
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) < 0) caml_uerror("clock_gettime", Nothing);
    return caml_copy_double((double)now.tv_sec + (double)now.tv_nsec / 1e9);
}

CAMLprim value dn_linux_host(value unit) {
    (void)unit;
    struct utsname host;
    if (uname(&host) < 0) caml_uerror("uname", Nothing);
    char name[sizeof host.machine + sizeof "-linux"];
    snprintf(name, sizeof name, "%s-linux", host.machine);
    return caml_copy_string(name);
}

CAMLprim value dn_signal_description(value signal) {
    int number = caml_convert_signal_number(Int_val(signal));
    const char *name = sigabbrev_np(number);
    char text[64];
    if (name)
        snprintf(text, sizeof text, "SIG%s (%d)", name, number);
    else if (number == SIGRTMIN)
        snprintf(text, sizeof text, "SIGRTMIN (%d)", number);
    else if (number == SIGRTMAX)
        snprintf(text, sizeof text, "SIGRTMAX (%d)", number);
    else if (number > SIGRTMIN && number < SIGRTMAX)
        snprintf(text, sizeof text, "SIGRTMIN+%d (%d)", number - SIGRTMIN, number);
    else
        snprintf(text, sizeof text, "%d", number);
    return caml_copy_string(text);
}

CAMLprim value dn_watch_open(value unit) {
    (void)unit;
    int fd = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
    if (fd < 0) caml_uerror("inotify_init1", Nothing);
    return Val_int(fd);
}

CAMLprim value dn_watch_add(value fd, value directory, value path) {
    uint32_t mask = IN_DONT_FOLLOW | IN_MODIFY | IN_ATTRIB | IN_CLOSE_WRITE |
        IN_DELETE_SELF | IN_MOVE_SELF;
    if (Bool_val(directory))
        mask |= IN_ONLYDIR | IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO | IN_EXCL_UNLINK;
    int watch = inotify_add_watch(Int_val(fd), String_val(path), mask);
    if (watch < 0) caml_uerror("inotify_add_watch", path);
    return Val_int(watch);
}

CAMLprim value dn_open_regular(value path) {
    /* A discovered build file can be replaced while coverage is being checked.
       Never read a final symlink or block opening a substituted FIFO. */
    int fd = open(String_val(path), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) caml_uerror("open", path);
    struct stat st;
    int error = fstat(fd, &st) < 0 ? errno : !S_ISREG(st.st_mode) ? EINVAL : 0;
    if (error) {
        close(fd);
        errno = error;
        caml_uerror("open regular file", path);
    }
    return Val_int(fd);
}

CAMLprim value dn_watch_check(value fd) {
    _Alignas(struct inotify_event) char buffer[8192];
    int changed = 0;
    for (;;) {
        ssize_t size = read(Int_val(fd), buffer, sizeof buffer);
        if (size < 0 && errno == EINTR) continue;
        if (size < 0 && errno == EAGAIN) return Val_int(changed);
        if (size <= 0) return Val_int(2);
        for (ssize_t pos = 0; pos < size;) {
            const struct inotify_event *event = (const void *)(buffer + pos);
            if (event->mask & (IN_Q_OVERFLOW | IN_IGNORED | IN_UNMOUNT | IN_DELETE_SELF | IN_MOVE_SELF))
                return Val_int(2);
            if (event->len == 0 || strcmp(event->name, ".git") != 0) changed = 1;
            pos += sizeof *event + event->len;
        }
    }
}

/* A batch for the precise toolchain watch. None means loss of coverage;
   Some [] means the queue is drained. Preserve .git and other literal names. */
CAMLprim value dn_watch_events(value fd) {
    CAMLparam1(fd);
    CAMLlocal4(events, name, pair, cell);
    _Alignas(struct inotify_event) char buffer[8192];
    ssize_t size;
    do { size = read(Int_val(fd), buffer, sizeof buffer); }
    while (size < 0 && errno == EINTR);
    if (size < 0 && errno == EAGAIN) size = 0;
    else if (size <= 0) CAMLreturn(Val_none);
    events = Val_emptylist;
    for (ssize_t pos = 0; pos < size;) {
        const struct inotify_event *event = (const void *)(buffer + pos);
        if (event->mask & (IN_Q_OVERFLOW | IN_IGNORED | IN_UNMOUNT | IN_DELETE_SELF | IN_MOVE_SELF))
            CAMLreturn(Val_none);
        name = caml_copy_string(event->len ? event->name : "");
        pair = caml_alloc_small(2, 0);
        Field(pair, 0) = Val_int(event->wd);
        Field(pair, 1) = name;
        cell = caml_alloc_small(2, 0);
        Field(cell, 0) = pair;
        Field(cell, 1) = events;
        events = cell;
        pos += sizeof *event + event->len;
    }
    cell = caml_alloc_small(1, 0);
    Field(cell, 0) = events;
    CAMLreturn(cell);
}

CAMLprim value dn_mkdtemp(value pattern) {
    CAMLparam1(pattern);
    CAMLlocal1(out);
    size_t len = caml_string_length(pattern);
    out = caml_alloc_string(len);
    memcpy(Bytes_val(out), String_val(pattern), len);
    if (!mkdtemp((char *)Bytes_val(out))) caml_uerror("mkdtemp", pattern);
    CAMLreturn(out);
}

/* readdir gives NULL for an error as for the end, and Unix.readdir and Sys.readdir do not tell
   them apart: the system call does. Every name but . and .., in no order; the descriptor is
   read from where it is, so it must be newly opened. */
CAMLprim value dn_directory_names(value directory) {
    CAMLparam0();
    CAMLlocal3(names, name, cell);
    int fd = Int_val(directory);
    _Alignas(struct dirent64) char buffer[8192];
    names = Val_emptylist;
    for (;;) {
        ssize_t size = syscall(SYS_getdents64, fd, buffer, sizeof buffer);
        if (size < 0) caml_uerror("read directory", Nothing);
        if (size == 0) CAMLreturn(names);
        for (ssize_t pos = 0; pos < size;) {
            const struct dirent64 *entry = (const void *)(buffer + pos);
            pos += entry->d_reclen;
            if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
            name = caml_copy_string(entry->d_name);
            cell = caml_alloc_small(2, 0);
            Field(cell, 0) = name;
            Field(cell, 1) = names;
            names = cell;
        }
    }
}

CAMLprim value dn_open_directory(value path) {
    int fd = open(String_val(path), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) caml_uerror("open directory", path);
    return Val_int(fd);
}

static value scratch_flock(value fd, int operation) {
    int rc;
    do {
        rc = flock(Int_val(fd), operation);
    } while (rc < 0 && errno == EINTR);
    if (rc < 0) caml_uerror("flock scratch", Nothing);
    return Val_unit;
}

CAMLprim value dn_flock_exclusive(value fd) {
    return scratch_flock(fd, LOCK_EX);
}

CAMLprim value dn_flock_unlock(value fd) {
    return scratch_flock(fd, LOCK_UN);
}

CAMLprim value dn_open_child_directory(value parent, value name) {
    struct open_how how = {
        .flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC,
        .resolve = RESOLVE_NO_SYMLINKS | RESOLVE_NO_XDEV | RESOLVE_BENEATH,
    };
    int fd = syscall(SYS_openat2, Int_val(parent), String_val(name), &how, sizeof how);
    if (fd < 0) caml_uerror("open scratch child directory", name);
    return Val_int(fd);
}

CAMLprim value dn_fd_path(value fd) {
    char path[64];
    snprintf(path, sizeof path, "/proc/self/fd/%d", Int_val(fd));
    return caml_copy_string(path);
}
