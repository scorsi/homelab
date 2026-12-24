#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/capability.h>
#include <linux/openat2.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

/* The signals that the runtime noted and has not handled. */
#define CAML_INTERNALS
#include <caml/alloc.h>
#include <caml/domain_state.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>
#undef CAML_INTERNALS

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
    if (getrlimit(RLIMIT_DATA, &limit) < 0) caml_uerror("prlimit64", Nothing);
    limit.rlim_cur = limit.rlim_max;
    if (setrlimit(RLIMIT_DATA, &limit) < 0) caml_uerror("prlimit64", Nothing);
    return unit;
}

CAMLprim value htp_no_new_privileges(value unit) {
    if (prctl(PR_SET_NO_NEW_PRIVS, 1UL, 0UL, 0UL, 0UL) < 0) caml_uerror("prctl", Nothing);
    return unit;
}

CAMLprim value htp_drop_capabilities(value unit) {
    struct __user_cap_header_struct header = { .version = _LINUX_CAPABILITY_VERSION_3 };
    const struct __user_cap_data_struct none[_LINUX_CAPABILITY_U32S_3] = {{0}};
    if (syscall(SYS_capset, &header, none) < 0) caml_uerror("capset", Nothing);
    return unit;
}

CAMLprim value htp_signals_noted(value unit) {
    (void)unit;
    return Val_bool(caml_check_pending_signals());
}

CAMLprim value htp_handle_noted_signals(value unit) {
    caml_set_action_pending(Caml_state);
    caml_process_pending_actions();
    return unit;
}

CAMLprim value htp_pidfd_kill(value process) {
    if (syscall(SYS_pidfd_send_signal, Int_val(process), SIGKILL, NULL, 0) < 0)
        caml_uerror("pidfd_send_signal", Nothing);
    return Val_unit;
}

/* Files */

CAMLprim value htp_open_path(value follow, value path) {
    int fd = open(String_val(path), O_PATH | O_CLOEXEC | (Bool_val(follow) ? 0 : O_NOFOLLOW));
    if (fd < 0) caml_uerror("openat", path);
    return Val_int(fd);
}

/* The descriptor that the call [call] gave for [name], when it is of a regular file. */
static value regular(int fd, const char *call, value name) {
    if (fd < 0) caml_uerror(call, name);
    struct stat st;
    int looked = fstat(fd, &st);
    if (looked < 0 || !S_ISREG(st.st_mode)) {
        int error = looked < 0 ? errno : EINVAL;
        close(fd);
        errno = error;
        caml_uerror(looked < 0 ? "fstat" : call, name);
    }
    return Val_int(fd);
}

/* O_NONBLOCK, in the two that follow: a FIFO is refused, not waited for. */

CAMLprim value htp_open_regular_at(value directory, value name) {
    int fd = openat(Int_val(directory), String_val(name),
                    O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    return regular(fd, "openat", name);
}

CAMLprim value htp_open_beneath(value directory, value path) {
    struct open_how how = {
        .flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC,
        .resolve = RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS | RESOLVE_NO_XDEV,
    };
    int fd = syscall(SYS_openat2, Int_val(directory), String_val(path), &how, sizeof how);
    return regular(fd, "openat2", path);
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
