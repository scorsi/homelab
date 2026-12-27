/* Start a program with its own limits and, when asked, bind mounts. Collect its end with the
   number of a signal. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>

CAMLprim value hlab_box_write_arguments(value fd, value text)
{
  /* Keep the OCaml string in place for one write of the entire record. */
  ssize_t written = write(Int_val(fd), String_val(text), caml_string_length(text));
  if (written < 0)
    caml_uerror("write", Nothing);
  return Val_long(written);
}

CAMLprim value hlab_box_exchange(value first, value second)
{
  caml_unix_check_path(first, "renameat2");
  caml_unix_check_path(second, "renameat2");
  if (renameat2(AT_FDCWD, String_val(first), AT_FDCWD, String_val(second), RENAME_EXCHANGE) != 0)
    caml_unix_error(errno, "renameat2", first);
  return Val_unit;
}

/* In the child: say why it could not start, and end. */
static _Noreturn void fail(int report)
{
  int error = errno;
  /* A pipe that is empty takes these bytes whole. */
  ssize_t written = write(report, &error, sizeof error);
  (void)written;
  _exit(127);
}

/* The soft and the hard limit of [resource]; a negative number of bytes sets none. */
static int limit_resource(int resource, long bytes)
{
  if (bytes < 0)
    return 0;
  struct rlimit limit = { (rlim_t)bytes, (rlim_t)bytes };
  return setrlimit(resource, &limit);
}

/* The kernel takes each map in one write. */
static void write_map(int report, const char *path, const char *text)
{
  int fd = open(path, O_WRONLY | O_CLOEXEC);
  if (fd < 0)
    fail(report);
  size_t length = strlen(text);
  ssize_t written = write(fd, text, length);
  if (written < 0)
    fail(report);
  if ((size_t)written != length) {
    errno = EIO;
    fail(report);
  }
  if (close(fd) != 0)
    fail(report);
}

static void bind_mount(int report, const char *source, const char *target)
{
  /* Pin both ends without following the last name, even if a path changes before mount. */
  int from = open(source, O_PATH | O_NOFOLLOW | O_CLOEXEC);
  if (from < 0)
    fail(report);
  int onto = open(target, O_PATH | O_NOFOLLOW | O_CLOEXEC);
  if (onto < 0)
    fail(report);
  struct stat source_stats, target_stats;
  if (fstat(from, &source_stats) != 0 || fstat(onto, &target_stats) != 0)
    fail(report);
  if (S_ISLNK(source_stats.st_mode) || S_ISLNK(target_stats.st_mode)) {
    errno = ELOOP;
    fail(report);
  }
  if (S_ISDIR(source_stats.st_mode) != S_ISDIR(target_stats.st_mode)) {
    errno = ENOTDIR;
    fail(report);
  }
  char from_fd[64], onto_fd[64];
  snprintf(from_fd, sizeof from_fd, "/proc/self/fd/%d", from);
  snprintf(onto_fd, sizeof onto_fd, "/proc/self/fd/%d", onto);
  if (mount(from_fd, onto_fd, NULL, MS_BIND, NULL) != 0)
    fail(report);
  close(onto);
  close(from);
}

static void bind_mounts(int report, value bindings)
{
  unsigned uid = (unsigned)geteuid(), gid = (unsigned)getegid();
  if (unshare(CLONE_NEWUSER | CLONE_NEWNS) != 0)
    fail(report);
  char map[64];
  write_map(report, "/proc/self/setgroups", "deny");
  snprintf(map, sizeof map, "%u %u 1\n", uid, uid);
  write_map(report, "/proc/self/uid_map", map);
  snprintf(map, sizeof map, "%u %u 1\n", gid, gid);
  write_map(report, "/proc/self/gid_map", map);
  if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) != 0)
    fail(report);
  for (; bindings != Val_emptylist; bindings = Field(bindings, 1)) {
    value binding = Field(bindings, 0);
    bind_mount(report, String_val(Field(binding, 0)), String_val(Field(binding, 1)));
  }
}

/* (program, arguments, (input, output, error), mask, (address space, data, bindings))
   to the number of the child. Limits are in bytes or -1. */
value hlab_box_spawn(value program, value arguments, value streams, value mask, value settings)
{
  CAMLparam5(program, arguments, streams, mask, settings);
  mlsize_t count = Wosize_val(arguments);
  /* The strings stay in OCaml's heap: nothing allocates there until the fork. */
  const char *path = String_val(program);
  char **argv = malloc((count + 1) * sizeof *argv);
  if (argv == NULL)
    caml_unix_error(ENOMEM, "malloc", program);
  for (mlsize_t i = 0; i < count; i++)
    argv[i] = (char *)(uintptr_t)String_val(Field(arguments, i));
  argv[count] = NULL;
  long address_space = Long_val(Field(settings, 0));
  long data = Long_val(Field(settings, 1));
  value bindings = Field(settings, 2);

  int report[2];
  if (pipe2(report, O_CLOEXEC) != 0) {
    int error = errno;
    free(argv);
    caml_unix_error(error, "pipe2", program);
  }
  pid_t child = fork();
  if (child == 0) {
    int copies[3];
    int failure = fcntl(report[1], F_DUPFD_CLOEXEC, 3);
    if (failure < 0)
      fail(report[1]);
    for (int i = 0; i < 3; i++) {
      copies[i] = fcntl(Int_val(Field(streams, i)), F_DUPFD_CLOEXEC, 3);
      if (copies[i] < 0)
        fail(failure);
    }
    for (int i = 0; i < 3; i++)
      if (dup2(copies[i], i) < 0)
        fail(failure);
    if (bindings != Val_emptylist)
      bind_mounts(failure, bindings);
    umask((mode_t)Int_val(mask));
    if (limit_resource(RLIMIT_AS, address_space) != 0 || limit_resource(RLIMIT_DATA, data) != 0)
      fail(failure);
    execv(path, argv);
    fail(failure);
  }
  int error = errno;
  free(argv);
  close(report[1]);
  if (child < 0) {
    close(report[0]);
    caml_unix_error(error, "fork", program);
  }
  int failed = 0;
  ssize_t got;
  do
    got = read(report[0], &failed, sizeof failed);
  while (got < 0 && errno == EINTR);
  error = errno;
  close(report[0]);
  if (got != 0) {
    int status;
    while (waitpid(child, &status, 0) < 0 && errno == EINTR)
      ;
    caml_unix_error(got == sizeof failed ? failed : error, "execve", program);
  }
  CAMLreturn(Val_int(child));
}

/* (number, block) to None while the child runs, or Some (signalled, status or signal). */
value hlab_box_collect(value pid, value block)
{
  CAMLparam2(pid, block);
  CAMLlocal1(ending);
  int status;
  pid_t got;
  do
    got = waitpid(Int_val(pid), &status, Bool_val(block) ? 0 : WNOHANG);
  while (got < 0 && errno == EINTR);
  if (got < 0)
    caml_uerror("waitpid", Nothing);
  if (got == 0)
    CAMLreturn(Val_none);
  ending = caml_alloc_tuple(2);
  Store_field(ending, 0, Val_bool(WIFSIGNALED(status)));
  Store_field(ending, 1, Val_int(WIFSIGNALED(status) ? WTERMSIG(status) : WEXITSTATUS(status)));
  CAMLreturn(caml_alloc_some(ending));
}
