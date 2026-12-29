#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/openat2.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

/* Unix.waitpid uses the runtime's portable Sys signal numbers. */
#define CAML_INTERNALS
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>
#undef CAML_INTERNALS

/* Time and signals */

CAMLprim value hte_monotonic_time(value unit) {
    (void)unit;
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) < 0) caml_uerror("clock_gettime", Nothing);
    return caml_copy_double((double)now.tv_sec + (double)now.tv_nsec / 1e9);
}

CAMLprim value hte_signal_number(value signal) {
    return Val_int(caml_convert_signal_number(Int_val(signal)));
}

/* The system calls for signals, and not the functions of the C library, which leave out the two
   signals that it keeps for itself. A mask has one bit for each of the 64 signals. */

static void change_mask(const uint64_t *mask, uint64_t *old) {
    syscall(SYS_rt_sigprocmask, SIG_SETMASK, mask, old, sizeof *mask);
}

CAMLprim value hte_reset_signals(value ignore_pipe) {
    /* The structure of the system starts with the handler. Its other fields are zeros: no flag
       and an empty mask. */
    unsigned long action[4] = {0};
    for (int signal = 1; signal <= 64; signal++) {
        if (signal == SIGKILL || signal == SIGSTOP) continue;
        int ignored = signal == SIGPIPE && Bool_val(ignore_pipe);
        action[0] = (unsigned long)(ignored ? SIG_IGN : SIG_DFL);
        syscall(SYS_rt_sigaction, signal, action, NULL, sizeof(uint64_t));
    }
    const uint64_t none = 0;
    change_mask(&none, NULL);
    return Val_unit;
}

CAMLprim value hte_block_signals(value unit) {
    (void)unit;
    const uint64_t all = UINT64_MAX;
    uint64_t old = 0;
    change_mask(&all, &old);
    return caml_alloc_initialized_string(sizeof old, (const char *)&old);
}

/* Runs the handlers of the signals that the runtime noted and has not handled yet. The runtime
   does not run the handler of a blocked signal: it is done here, on the word of its own table. */
CAMLprim value hte_run_noted_handlers(value unit) {
    for (int signal = 1; signal < NSIG; signal++) {
        atomic_uintnat *word = &caml_pending_signals[(signal - 1) / BITS_PER_WORD];
        uintnat bit = (uintnat)1 << ((signal - 1) % BITS_PER_WORD);
        if (!(atomic_fetch_and(word, ~bit) & bit)) continue;
        caml_result result = caml_execute_signal_res(signal);
        if (caml_result_is_exception(result)) {
            /* The runtime comes back to those that are left. */
            caml_set_action_pending(Caml_state);
            (void)caml_get_value_or_raise(result);
        }
    }
    return unit;
}

CAMLprim value hte_restore_signals(value mask) {
    uint64_t old;
    memcpy(&old, String_val(mask), sizeof old);
    change_mask(&old, NULL);
    return Val_unit;
}

/* Processes and namespaces */

CAMLprim value hte_die_with_parent(value unit) {
    if (prctl(PR_SET_PDEATHSIG, (unsigned long)SIGKILL) < 0) caml_uerror("prctl", Nothing);
    return unit;
}

CAMLprim value hte_leave_process_group(value unit) {
    if (setpgid(0, 0) < 0) caml_uerror("setpgid", Nothing);
    return unit;
}

CAMLprim value hte_unshare_namespaces(value unit) {
    if (unshare(CLONE_NEWUSER | CLONE_NEWPID | CLONE_NEWIPC) < 0) caml_uerror("unshare", Nothing);
    return unit;
}

CAMLprim value hte_pidfd_open(value pid) {
    int fd = syscall(SYS_pidfd_open, Int_val(pid), 0);
    if (fd < 0) caml_uerror("pidfd_open", Nothing);
    return Val_int(fd);
}

CAMLprim value hte_kill_all(value unit) {
    if (kill(-1, SIGKILL) < 0 && errno != ESRCH) caml_uerror("kill", Nothing);
    return unit;
}

CAMLprim value hte_close_from(value first) {
    if (syscall(SYS_close_range, Int_val(first), UINT_MAX, 0) < 0)
        caml_uerror("close_range", Nothing);
    return Val_unit;
}

CAMLprim value hte_duplicate_closing(value descriptor, value number) {
    if (dup3(Int_val(descriptor), Int_val(number), O_CLOEXEC) < 0) caml_uerror("dup3", Nothing);
    return Val_unit;
}

CAMLprim value hte_set_data_limit(value bytes) {
    struct rlimit limit;
    if (getrlimit(RLIMIT_DATA, &limit) < 0) caml_uerror("prlimit64", Nothing);
    limit.rlim_cur = Long_val(bytes);
    if (setrlimit(RLIMIT_DATA, &limit) < 0) caml_uerror("prlimit64", Nothing);
    return Val_unit;
}

/* A call of execve whose memory was taken beforehand: the call itself allocates nothing, so that
   a limit on the memory of the process can be set in between. It is never freed: the process
   makes the call, or ends. */
struct execution {
    char *path;
    char **arguments;
    char **environment;
};

CAMLprim value hte_prepare_execution(value path, value arguments, value environment) {
    struct execution *call = caml_stat_alloc(sizeof *call);
    call->path = caml_stat_strdup(String_val(path));
    call->arguments = caml_unix_cstringvect(arguments, "execve");
    call->environment = caml_unix_cstringvect(environment, "execve");
    return caml_copy_nativeint((intnat)call);
}

CAMLprim value hte_execute(value prepared) {
    const struct execution *call = (const struct execution *)Nativeint_val(prepared);
    execve(call->path, call->arguments, call->environment);
    caml_uerror("execve", Nothing);
}

/* Locks */

CAMLprim value hte_flock_exclusive(value descriptor) {
    int fd = Int_val(descriptor);
    caml_enter_blocking_section();
    int status = flock(fd, LOCK_EX);
    caml_leave_blocking_section();
    if (status < 0) caml_uerror("flock", Nothing);
    return Val_unit;
}

/* Directories and their entries */

CAMLprim value hte_open_directory(value path) {
    int fd = open(String_val(path), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) caml_uerror("openat", path);
    return Val_int(fd);
}

static value open_resolving(value directory, value path, uint64_t flags, uint64_t resolve) {
    struct open_how how = {
        .flags = flags | O_CLOEXEC,
        .resolve = RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS | resolve,
    };
    int fd = syscall(SYS_openat2, Int_val(directory), String_val(path), &how, sizeof how);
    if (fd < 0) caml_uerror("openat2", path);
    return Val_int(fd);
}

static value open_below(value directory, value path, uint64_t flags) {
    return open_resolving(directory, path, flags, RESOLVE_NO_XDEV);
}

CAMLprim value hte_open_directory_at(value directory, value name) {
    return open_below(directory, name, O_RDONLY | O_DIRECTORY);
}

CAMLprim value hte_open_directory_path_at(value directory, value name) {
    return open_below(directory, name, O_PATH | O_DIRECTORY);
}

CAMLprim value hte_open_beneath(value directory, value path, value read) {
    /* O_NONBLOCK: a FIFO is opened, not waited for. */
    return open_below(directory, path, Bool_val(read) ? O_RDONLY | O_NONBLOCK : O_PATH);
}

CAMLprim value hte_open_entry_at(value directory, value name, value is_directory) {
    /* O_NONBLOCK: a FIFO put there since the entry was looked at is opened, not waited for. */
    return open_resolving(directory, name,
                          O_RDONLY | (Bool_val(is_directory) ? O_DIRECTORY : O_NONBLOCK), 0);
}

CAMLprim value hte_open_no_follow(value path) {
    /* O_NONBLOCK: a FIFO is opened, not waited for. */
    int fd = open(String_val(path), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) caml_uerror("openat", path);
    return Val_int(fd);
}

CAMLprim value hte_rename_at(value source, value name, value target, value new_name) {
    if (syscall(SYS_renameat2, Int_val(source), String_val(name), Int_val(target),
                String_val(new_name), 0) < 0)
        caml_uerror("renameat2", new_name);
    return Val_unit;
}

/* readdir gives NULL for an error as for the end, and Unix.readdir and Sys.readdir do not tell
   them apart: the system call does. */
CAMLprim value hte_names(value directory) {
    CAMLparam0();
    CAMLlocal3(names, name, cell);
    int fd = Int_val(directory);
    _Alignas(struct dirent64) char buffer[8192];
    names = Val_emptylist;
    lseek(fd, 0, SEEK_SET);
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

static value identity_of(const struct stat *st) {
    value identity = caml_alloc_small(2, 0);
    Field(identity, 0) = Val_long(st->st_dev);
    Field(identity, 1) = Val_long(st->st_ino);
    return identity;
}

CAMLprim value hte_identity(value descriptor) {
    struct stat st;
    if (fstat(Int_val(descriptor), &st) < 0) caml_uerror("fstat", Nothing);
    return identity_of(&st);
}

static void look_at(value directory, value name, struct stat *st) {
    if (fstatat(Int_val(directory), String_val(name), st, AT_SYMLINK_NOFOLLOW) < 0)
        caml_uerror("newfstatat", name);
}

CAMLprim value hte_identity_at(value directory, value name) {
    struct stat st;
    look_at(directory, name, &st);
    return identity_of(&st);
}

CAMLprim value hte_look_at(value directory, value name) {
    struct stat st;
    look_at(directory, name, &st);
    value found = caml_alloc_small(3, 0);
    Field(found, 0) = Val_int(st.st_mode);
    Field(found, 1) = Val_long(st.st_dev);
    Field(found, 2) = Val_long(st.st_ino);
    return found;
}

CAMLprim value hte_mode_at(value directory, value name) {
    struct stat st;
    look_at(directory, name, &st);
    return Val_int(st.st_mode);
}

/* fchmod refuses a descriptor of O_PATH. Its entry of /proc leads to what it was opened on, and to
   nothing that took the name since. */
CAMLprim value hte_chmod_opened(value opened, value mode) {
    char path[32];
    snprintf(path, sizeof path, "/proc/self/fd/%d", Int_val(opened));
    if (fchmodat(AT_FDCWD, path, Int_val(mode), 0) < 0)
        caml_uerror("fchmodat", Nothing);
    return Val_unit;
}

CAMLprim value hte_make_directory_at(value directory, value name, value mode) {
    if (mkdirat(Int_val(directory), String_val(name), Int_val(mode)) < 0)
        caml_uerror("mkdirat", name);
    return Val_unit;
}

CAMLprim value hte_create_at(value directory, value name, value mode) {
    int fd = openat(Int_val(directory), String_val(name),
                    O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, Int_val(mode));
    if (fd < 0) caml_uerror("openat", name);
    return Val_int(fd);
}

CAMLprim value hte_pread(value descriptor, value bytes, value position, value length,
                         value offset) {
    ssize_t count = pread(Int_val(descriptor), Bytes_val(bytes) + Long_val(position),
                          Long_val(length), Long_val(offset));
    if (count < 0) caml_uerror("pread64", Nothing);
    return Val_long(count);
}

CAMLprim value hte_unlink_at(value directory, value name, value is_directory) {
    int flags = Bool_val(is_directory) ? AT_REMOVEDIR : 0;
    if (unlinkat(Int_val(directory), String_val(name), flags) < 0) caml_uerror("unlinkat", name);
    return Val_unit;
}
