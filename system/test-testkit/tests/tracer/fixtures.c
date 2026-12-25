#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <caml/mlvalues.h>

static void check(bool passed)
{
    if (!passed)
        _exit(90);
}

static void wait_ok(pid_t pid)
{
    int status;
    check(waitpid(pid, &status, 0) == pid);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static pid_t child(void)
{
    pid_t pid = fork();
    check(pid >= 0);
    return pid;
}

static void *thread_call(void *unused)
{
    (void)unused;
    check(syscall(SYS_getpgid, 0) > 0);
    return NULL;
}

static void exec_leaf(const char *self, const char *leaf)
{
    execl(self, self, leaf, "", (char *)NULL);
    _exit(91);
}

static void *thread_exec(void *self)
{
    exec_leaf(self, "leaf-status");
    return NULL;
}

static void tree(const char *self, const char *path)
{
    char input;
    const char bytes[] = "A\"\\\n\t\r\001\377Z";
    int fd = openat(AT_FDCWD, path, O_RDWR);
    check(fd >= 0);
    check(syscall(SYS_read, fd, &input, 1) == 1 && input == 'x');
    check(syscall(SYS_write, fd, bytes, sizeof(bytes) - 1) == sizeof(bytes) - 1);
    check(close(fd) == 0);
    pid_t first = child();
    if (first == 0) {
        pid_t grandchild = child();
        if (grandchild == 0)
            exec_leaf(self, "leaf");
        wait_ok(grandchild);
        _exit(0);
    }
    wait_ok(first);
    pid_t second = child();
    if (second == 0)
        _exit(0);
    wait_ok(second);
    pthread_t thread;
    check(pthread_create(&thread, NULL, thread_call, NULL) == 0);
    check(pthread_join(thread, NULL) == 0);
}

static void ranks(void)
{
    for (int n = 0; n < 2; ++n) {
        pid_t pid = child();
        if (pid == 0) {
            check(syscall(SYS_getpgid, 0) > 0);
            long result = syscall(SYS_getpgid, 0);
            if (n == 1)
                check(result == -1 && errno == EIO);
            else
                check(result > 0);
            _exit(0);
        }
        wait_ok(pid);
    }
}

static void onward(void)
{
    check(syscall(SYS_getpgid, 0) > 0);
    for (int n = 0; n < 2; ++n)
        check(syscall(SYS_getpgid, 0) == -1 && errno == EIO);
}

static void open_how(const char *path)
{
    int parent = open(path, O_RDONLY | O_DIRECTORY);
    check(parent >= 0);
    const struct open_how how = {
        .flags = O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,
        .mode = 0640,
        .resolve = RESOLVE_NO_SYMLINKS | RESOLVE_BENEATH
    };
    long fd = syscall(SYS_openat2, parent, "data", &how, sizeof(how));
    check(fd >= 0);
    check(close((int)fd) == 0);
    check(syscall(SYS_openat2, parent, "data", (void *)NULL, sizeof(how)) == -1 && errno == EFAULT);
    check(close(parent) == 0);
}

static void await_gate(const char *path)
{
    const struct timespec pause = { .tv_nsec = 10000000 };
    for (int n = 0; n < 1000; ++n) {
        if (access(path, F_OK) == 0)
            return;
        check(errno == ENOENT);
        nanosleep(&pause, NULL);
    }
    _exit(92);
}

static double seconds(void)
{
    struct timespec stamp;
    check(clock_gettime(CLOCK_MONOTONIC, &stamp) == 0);
    return (double)stamp.tv_sec + (double)stamp.tv_nsec / 1000000000;
}

static volatile sig_atomic_t handled;

static void handle_interrupt(int signal_number)
{
    (void)signal_number;
    syscall(SYS_getpgid, 0);
    handled = 1;
}

static long read_byte(int fd, char *byte, long unused)
{
    /* On Linux x86-64, syscall forwards this unused fourth argument to the kernel. */
    return syscall(SYS_read, fd, byte, 1, unused, 0L, 0L);
}

static void restarted_read(const char *path, const char *mode)
{
    bool kernel_restart = strcmp(mode, "restart") == 0;
    bool interrupted = strcmp(mode, "uninterrupted") != 0;
    bool changed = strcmp(mode, "changed-retry") == 0;
    struct sigaction action = {
        .sa_handler = handle_interrupt,
        .sa_flags = kernel_restart ? SA_RESTART : 0
    };
    check(sigemptyset(&action.sa_mask) == 0);
    check(sigaction(SIGUSR1, &action, NULL) == 0);
    int fd = openat(AT_FDCWD, path, O_RDWR);
    check(fd >= 0);
    char byte, other;
    long count = read_byte(fd, &byte, 0L);
    check((handled != 0) == interrupted);
    if (interrupted && !kernel_restart) {
        check(count == -1 && errno == EINTR);
        if (changed) {
            check(read_byte(fd, &other, 0L) == -1 && errno == EIO);
            return;
        }
        long unused = strcmp(mode, "unused-argument-retry") == 0 ? 123L : 0L;
        count = read_byte(fd, &byte, unused);
    }
    check(count == 1 && byte == 'x');
    check(read_byte(fd, &byte, 0L) == -1 && errno == EIO);
}

CAMLprim value tracer_fixture(value executable, value name, value file)
{
    char *self = (char *)String_val(executable);
    const char *fixture = String_val(name);
    const char *path = String_val(file);
    if (strcmp(fixture, "tree") == 0)
        tree(self, path);
    else if (strcmp(fixture, "exec-thread") == 0) {
        pthread_t thread;
        check(pthread_create(&thread, NULL, thread_exec, self) == 0);
        check(pthread_join(thread, NULL) == 0);
        _exit(95);
    } else if (strcmp(fixture, "leaf") == 0)
        _exit(0);
    else if (strcmp(fixture, "leaf-status") == 0)
        _exit(29);
    else if (strcmp(fixture, "indexes") == 0) {
        check(syscall(SYS_getpgid, 0) > 0);
        syscall(SYS_getsid, 0);
        check(syscall(SYS_getpgid, 0) > 0);
        _exit(23);
    } else if (strcmp(fixture, "error") == 0) {
        check(syscall(SYS_unlinkat, AT_FDCWD, path, 0) == -1 && errno == EIO);
        check(access(path, F_OK) == 0);
    } else if (strcmp(fixture, "close") == 0 || strcmp(fixture, "result-close") == 0) {
        pid_t pid = child();
        if (pid != 0) {
            wait_ok(pid);
            _exit(0);
        }
        int fd = openat(AT_FDCWD, path, O_RDONLY);
        check(fd >= 0);
        check(syscall(SYS_close, fd) == -1 && errno == EIO);
        char byte;
        ssize_t size = syscall(SYS_read, fd, &byte, 1);
        if (strcmp(fixture, "close") == 0)
            check(size == -1 && errno == EBADF);
        else
            check(size == 1 && byte == 'x');
    } else if (strcmp(fixture, "result") == 0) {
        check(syscall(SYS_unlinkat, AT_FDCWD, path, 0) == 47);
        check(access(path, F_OK) == 0);
    } else if (strcmp(fixture, "write") == 0) {
        int fd = openat(AT_FDCWD, path, O_WRONLY);
        check(fd >= 0);
        check(syscall(SYS_write, fd, "done", 4) == 4);
    } else if (strcmp(fixture, "delay") == 0) {
        double before = seconds();
        check(syscall(SYS_getpgid, 0) > 0);
        double elapsed = seconds() - before;
        /* There is no upper latency guarantee for a loaded host; ten seconds is a watchdog. */
        check(elapsed >= 0.120 && elapsed < 10.0);
    } else if (strcmp(fixture, "rank") == 0)
        ranks();
    else if (strcmp(fixture, "onward") == 0)
        onward();
    else if (strcmp(fixture, "open-how") == 0)
        open_how(path);
    else if (strcmp(fixture, "restart") == 0 || strcmp(fixture, "uninterrupted") == 0 ||
              strcmp(fixture, "same-retry") == 0 || strcmp(fixture, "changed-retry") == 0 ||
              strcmp(fixture, "unused-argument-retry") == 0) {
        pid_t pid = child();
        if (pid == 0) {
            restarted_read(path, fixture);
            _exit(0);
        }
        wait_ok(pid);
    } else if (strcmp(fixture, "control") == 0 || strcmp(fixture, "rendezvous") == 0 ||
               strcmp(fixture, "single-hold") == 0) {
        if (strcmp(fixture, "single-hold") != 0 && child() == 0) {
            await_gate(path);
            if (strcmp(fixture, "rendezvous") == 0)
                check(syscall(SYS_getpgid, 0) > 0);
            _exit(0);
        }
        check(syscall(SYS_getpgid, 0) > 0);
        char byte;
        check(read(STDIN_FILENO, &byte, 1) == 0);
        syscall(SYS_getgid);
    } else if (strcmp(fixture, "blocked") == 0) {
        int fd = openat(AT_FDCWD, path, O_RDWR);
        check(fd >= 0);
        char byte;
        syscall(SYS_read, fd, &byte, 1);
        _exit(93);
    } else if (strcmp(fixture, "orphan") == 0) {
        if (child() != 0)
            _exit(23);
        await_gate(path);
        check(syscall(SYS_getpgid, 0) > 0);
        _exit(17);
    } else if (strcmp(fixture, "short-lived-creators") == 0) {
        for (int n = 0; n < 24; ++n) {
            pid_t creator = child();
            if (creator == 0) {
                if (child() != 0)
                    _exit(0);
                await_gate(path);
                check(syscall(SYS_getpgid, 0) > 0);
                _exit(17);
            }
            wait_ok(creator);
        }
        _exit(23);
    } else
        _exit(94);
    _exit(0);
}
