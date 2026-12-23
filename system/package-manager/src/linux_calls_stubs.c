#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <string.h>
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

static value rename_at(int source, value name, int target, value new_name, unsigned flags) {
    if (syscall(SYS_renameat2, source, String_val(name), target, String_val(new_name), flags) < 0)
        caml_uerror("renameat2", new_name);
    return Val_unit;
}

CAMLprim value hp_rename_new(value source, value target) {
    return rename_at(AT_FDCWD, source, AT_FDCWD, target, RENAME_NOREPLACE);
}

CAMLprim value hp_signal_number(value signal) {
    return Val_int(caml_convert_signal_number(Int_val(signal)));
}

static value open_directory_at(int directory, value name) {
    int fd = openat(directory, String_val(name), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) caml_uerror("openat", name);
    return Val_int(fd);
}

CAMLprim value hp_open_directory(value path) {
    return open_directory_at(AT_FDCWD, path);
}

CAMLprim value hp_open_directory_at(value directory, value name) {
    return open_directory_at(Int_val(directory), name);
}

/* readdir gives NULL for an error as for the end, and Unix.readdir and Sys.readdir do not tell
   them apart: the system call does. */
CAMLprim value hp_names(value directory) {
    CAMLparam0();
    CAMLlocal3(names, name, cell);
    int fd = Int_val(directory);
    _Alignas(struct dirent64) char buffer[8192];
    names = Val_emptylist;
    if (lseek(fd, 0, SEEK_SET) < 0) caml_uerror("lseek", Nothing);
    for (;;) {
        ssize_t size = syscall(SYS_getdents64, fd, buffer, sizeof buffer);
        if (size < 0) caml_uerror("getdents64", Nothing);
        if (size == 0) CAMLreturn(names);
        for (ssize_t position = 0; position < size;) {
            const struct dirent64 *entry = (const void *)(buffer + position);
            position += entry->d_reclen;
            if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
            name = caml_copy_string(entry->d_name);
            cell = caml_alloc_small(2, 0);
            Field(cell, 0) = name;
            Field(cell, 1) = names;
            names = cell;
        }
    }
}

CAMLprim value hp_mode_at(value directory, value name) {
    struct stat st;
    if (fstatat(Int_val(directory), String_val(name), &st, AT_SYMLINK_NOFOLLOW) < 0)
        caml_uerror("fstatat", name);
    return Val_int(st.st_mode);
}

CAMLprim value hp_chmod_at(value directory, value name, value mode) {
    if (fchmodat(Int_val(directory), String_val(name), Int_val(mode), 0) < 0)
        caml_uerror("fchmodat", name);
    return Val_unit;
}

CAMLprim value hp_unlink_at(value directory, value name, value is_directory) {
    int flags = Bool_val(is_directory) ? AT_REMOVEDIR : 0;
    if (unlinkat(Int_val(directory), String_val(name), flags) < 0) caml_uerror("unlinkat", name);
    return Val_unit;
}

CAMLprim value hp_move_new(value source, value name, value target, value new_name) {
    return rename_at(Int_val(source), name, Int_val(target), new_name, RENAME_NOREPLACE);
}

CAMLprim value hp_move(value source, value name, value target, value new_name) {
    return rename_at(Int_val(source), name, Int_val(target), new_name, 0);
}
