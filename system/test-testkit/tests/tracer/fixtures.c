#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/time.h>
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

static void beneath(char *joined, size_t size, const char *directory, const char *leaf)
{
    check((size_t)snprintf(joined, size, "%s/%s", directory, leaf) < size);
}

static void opened(long fd)
{
    check(fd >= 0);
    check(syscall(SYS_close, fd) == 0);
}

static void open_at(const char *path, long flags)
{
    opened(syscall(SYS_openat, AT_FDCWD, path, flags, 0600));
}

static void open_old(const char *path, long flags)
{
    opened(syscall(SYS_open, path, flags, 0600));
}

static void open_structure(int parent, const char *leaf, uint64_t flags)
{
    const struct open_how how = { .flags = flags, .mode = (flags & O_CREAT) != 0 ? 0600 : 0 };
    opened(syscall(SYS_openat2, parent, leaf, &how, sizeof(how)));
}

/* The getpgid calls mark where the openings of the fixture begin, and stand among them. */
static void writing_opens(const char *directory)
{
    char data[4096], made_at[4096], made_old[4096], absent[4096];
    beneath(data, sizeof(data), directory, "data");
    beneath(made_at, sizeof(made_at), directory, "made-openat");
    beneath(made_old, sizeof(made_old), directory, "made-open");
    beneath(absent, sizeof(absent), directory, "absent");
    check(syscall(SYS_getpgid, 0) > 0);
    open_old(data, O_RDONLY);
    open_at(data, O_RDONLY);
    open_at(data, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC);
    int parent = (int)syscall(SYS_openat, AT_FDCWD, directory, O_RDONLY | O_DIRECTORY, 0);
    check(parent >= 0);
    check(syscall(SYS_openat, AT_FDCWD, absent, O_RDONLY, 0) == -1 && errno == ENOENT);
    open_at(data, O_WRONLY);
    open_old(data, O_WRONLY);
    open_at(data, O_RDWR);
    open_at(data, O_ACCMODE);
    open_old(data, O_ACCMODE);
    check(syscall(SYS_getpgid, 0) > 0);
    open_at(made_at, O_RDONLY | O_CREAT);
    open_old(made_old, O_WRONLY | O_CREAT | O_EXCL);
    open_at(data, O_RDONLY | O_APPEND);
    open_at(data, O_WRONLY | O_APPEND);
    open_at(data, O_RDONLY | O_TRUNC);
    check(syscall(SYS_openat, AT_FDCWD, directory, O_RDONLY | O_TMPFILE, 0600) == -1
          && errno == EINVAL);
    open_at(directory, O_RDWR | O_TMPFILE);
    check(syscall(SYS_openat, AT_FDCWD, absent, O_WRONLY, 0) == -1 && errno == ENOENT);
    open_structure(parent, "data", O_RDONLY);
    open_structure(parent, "data", O_RDONLY | O_CLOEXEC);
    open_structure(parent, "data", O_WRONLY);
    open_structure(parent, "data", O_RDWR);
    open_structure(parent, "made-openat2", O_RDONLY | O_CREAT);
    open_structure(parent, "data", O_RDONLY | O_APPEND);
    open_structure(parent, "data", O_RDONLY | O_TRUNC);
    check(syscall(SYS_openat2, parent, "data", (void *)NULL, sizeof(struct open_how)) == -1
          && errno == EFAULT);
    /* Unmapped, not protected: a tracer reads a page that the program may not. */
    void *gone = mmap(NULL, 4096, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    check(gone != MAP_FAILED);
    check(munmap(gone, 4096) == 0);
    check(syscall(SYS_openat2, parent, "data", gone, sizeof(struct open_how)) == -1
          && errno == EFAULT);
    check(syscall(SYS_getpgid, 0) > 0);
    check(close(parent) == 0);
}

static void ruled_opens(const char *directory)
{
    char data[4096];
    beneath(data, sizeof(data), directory, "data");
    const struct open_how how = { .flags = O_RDONLY };
    check(syscall(SYS_getpgid, 0) > 0);
    check(syscall(SYS_open, data, O_RDONLY, 0) == -1 && errno == EIO);
    check(syscall(SYS_openat2, AT_FDCWD, data, &how, sizeof(how)) == -1 && errno == EIO);
    open_old(data, O_RDONLY);
    open_old(data, O_WRONLY);
}

static const char *blocked_fifo;
static volatile sig_atomic_t peer = -1;

static void open_peer(int signal_number)
{
    (void)signal_number;
    peer = (int)syscall(SYS_openat, AT_FDCWD, blocked_fifo, O_RDWR, 0);
}

/* The open waits for the other end of a FIFO until the handler of an alarm opens it; the
   kernel then starts the open again. */
static void restarted_open(const char *path, int flags)
{
    const struct itimerval alarm_once = { .it_value = { .tv_usec = 500000 } };
    blocked_fifo = path;
    peer = -1;
    check(setitimer(ITIMER_REAL, &alarm_once, NULL) == 0);
    long fd = syscall(SYS_open, path, flags, 0);
    check(peer >= 0);
    opened(fd);
    check(close(peer) == 0);
}

static void restarted_opens(const char *directory)
{
    char reading[4096], writing[4096];
    beneath(reading, sizeof(reading), directory, "read-fifo");
    beneath(writing, sizeof(writing), directory, "write-fifo");
    struct sigaction action = { .sa_handler = open_peer, .sa_flags = SA_RESTART };
    check(sigemptyset(&action.sa_mask) == 0);
    check(sigaction(SIGALRM, &action, NULL) == 0);
    check(syscall(SYS_getpgid, 0) > 0);
    restarted_open(reading, O_RDONLY);
    restarted_open(writing, O_WRONLY);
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
    else if (strcmp(fixture, "writing-opens") == 0)
        writing_opens(path);
    else if (strcmp(fixture, "ruled-opens") == 0)
        ruled_opens(path);
    else if (strcmp(fixture, "restarted-opens") == 0)
        restarted_opens(path);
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
