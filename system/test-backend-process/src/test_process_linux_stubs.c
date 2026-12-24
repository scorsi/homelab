#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/openat2.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>

/* Namespaces and mounts */

CAMLprim value htp_unshare_namespaces(value unit) {
    if (unshare(CLONE_NEWUSER | CLONE_NEWNS | CLONE_NEWPID) < 0) caml_uerror("unshare", Nothing);
    return unit;
}

/* The argument of an error is the path of the call, for its diagnostic. */
static void mount_error(const char *call, const char *path) {
    int error = errno;
    value shown = caml_copy_string(path);
    errno = error;
    caml_uerror(call, shown);
}

static int set_read_only(const char *path, int read_only, unsigned flags) {
    struct mount_attr attributes = {
        .attr_set = read_only ? MOUNT_ATTR_RDONLY : 0,
        .attr_clr = read_only ? 0 : MOUNT_ATTR_RDONLY,
    };
    return syscall(SYS_mount_setattr, AT_FDCWD, path, flags, &attributes, sizeof attributes);
}

CAMLprim value htp_make_mounts_private(value unit) {
    if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) < 0) mount_error("mount", "/");
    return unit;
}

CAMLprim value htp_make_all_read_only(value unit) {
    if (set_read_only("/", 1, AT_RECURSIVE) < 0) mount_error("mount_setattr", "/");
    return unit;
}

CAMLprim value htp_mount_empty_directory(value path) {
    CAMLparam1(path);
    if (mount("tmpfs", String_val(path), "tmpfs", 0, "mode=0555") < 0) caml_uerror("mount", path);
    if (set_read_only(String_val(path), 1, 0) < 0) caml_uerror("mount_setattr", path);
    CAMLreturn(Val_unit);
}

CAMLprim value htp_make_directory_in_empty(value path, value name) {
    CAMLparam2(path, name);
    char below[PATH_MAX];
    int length = snprintf(below, sizeof below, "%s/%s", String_val(path), String_val(name));
    if (length < 0 || (size_t)length >= sizeof below) {
        errno = ENAMETOOLONG;
        caml_uerror("mkdir", name);
    }
    if (set_read_only(String_val(path), 0, 0) < 0) caml_uerror("mount_setattr", path);
    if (mkdir(below, 0555) < 0) mount_error("mkdir", below);
    if (set_read_only(String_val(path), 1, 0) < 0) caml_uerror("mount_setattr", path);
    CAMLreturn(Val_unit);
}

CAMLprim value htp_bind(value descriptor, value path, value writable) {
    CAMLparam3(descriptor, path, writable);
    char source[sizeof "/proc/self/fd/" + 3 * sizeof(int)];
    snprintf(source, sizeof source, "/proc/self/fd/%d", Int_val(descriptor));
    if (mount(source, String_val(path), NULL, MS_BIND, NULL) < 0) caml_uerror("mount", path);
    if (set_read_only(String_val(path), !Bool_val(writable), 0) < 0)
        caml_uerror("mount_setattr", path);
    CAMLreturn(Val_unit);
}

CAMLprim value htp_mount_proc(value unit) {
    if (mount("proc", "/proc", "proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL) < 0)
        mount_error("mount", "/proc");
    return unit;
}

/* Processes */

CAMLprim value htp_lift_data_limit(value unit) {
    struct rlimit limit;
    if (getrlimit(RLIMIT_DATA, &limit) < 0) caml_uerror("getrlimit", Nothing);
    limit.rlim_cur = limit.rlim_max;
    if (setrlimit(RLIMIT_DATA, &limit) < 0) caml_uerror("setrlimit", Nothing);
    return unit;
}

CAMLprim value htp_gain_no_privilege(value unit) {
    if (prctl(PR_SET_NO_NEW_PRIVS, 1UL, 0UL, 0UL, 0UL) < 0) caml_uerror("prctl", Nothing);
    return unit;
}

/* Files */

CAMLprim value htp_open_path(value path) {
    int fd = open(String_val(path), O_PATH | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) caml_uerror("open", path);
    return Val_int(fd);
}

CAMLprim value htp_open_beneath(value directory, value path) {
    CAMLparam2(directory, path);
    /* O_NONBLOCK: a FIFO is refused, not waited for. */
    struct open_how how = {
        .flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC,
        .resolve = RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS | RESOLVE_NO_XDEV,
    };
    int fd = syscall(SYS_openat2, Int_val(directory), String_val(path), &how, sizeof how);
    if (fd < 0) caml_uerror("openat2", path);
    struct stat st;
    int looked = fstat(fd, &st);
    if (looked < 0 || !S_ISREG(st.st_mode)) {
        int error = looked < 0 ? errno : EINVAL;
        close(fd);
        errno = error;
        caml_uerror(looked < 0 ? "fstat" : "openat2", path);
    }
    CAMLreturn(Val_int(fd));
}

CAMLprim value htp_make_link_at(value directory, value name, value target) {
    if (symlinkat(String_val(target), Int_val(directory), String_val(name)) < 0)
        caml_uerror("symlinkat", name);
    return Val_unit;
}

CAMLprim value htp_read_link_at(value directory, value name) {
    /* No target is longer than PATH_MAX - 1 bytes. */
    char target[PATH_MAX];
    ssize_t length = readlinkat(Int_val(directory), String_val(name), target, sizeof target);
    if (length < 0) caml_uerror("readlinkat", name);
    return caml_alloc_initialized_string(length, target);
}
