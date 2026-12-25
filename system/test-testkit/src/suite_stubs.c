/* The listing of a directory that reports every error, and the removal of the work directory,
   which the frame of a suite needs. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>

struct entry {
  uint64_t inode;
  int64_t offset;
  uint16_t length;
  uint8_t type;
  char name[];
};

static void raise_error(const char *call, int error)
{
  caml_raise_sys_error(caml_alloc_sprintf("%s: %s", call, strerror(error)));
}

/* The names in the directory; [raise] is how a failed call is raised, and does not return. */
static value list_entries(value path, void (*raise)(const char *, int))
{
  CAMLparam1(path);
  CAMLlocal3(list, name, cell);
  _Alignas(struct entry) char buffer[8192];
  int fd = open(String_val(path), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0)
    raise("open", errno);
  list = Val_emptylist;
  for (;;) {
    long count = syscall(SYS_getdents64, fd, buffer, sizeof buffer);
    if (count < 0) {
      int error = errno;
      close(fd);
      raise("getdents64", error);
    }
    if (count == 0)
      break;
    for (long at = 0; at < count;) {
      const struct entry *entry = (const struct entry *)(const void *)(buffer + at);
      if (strcmp(entry->name, ".") != 0 && strcmp(entry->name, "..") != 0) {
        name = caml_copy_string(entry->name);
        cell = caml_alloc_small(2, Tag_cons);
        Field(cell, 0) = name;
        Field(cell, 1) = list;
        list = cell;
      }
      at += entry->length;
    }
  }
  if (close(fd) != 0)
    raise("close", errno);
  CAMLreturn(list);
}

value hlab_testkit_entries(value path)
{
  return list_entries(path, raise_error);
}

static void raise_unix(const char *call, int error)
{
  caml_unix_error(error, call, Nothing);
}

/* The same, a failed call being a [Unix_error]. */
value hlab_testkit_names(value path)
{
  return list_entries(path, raise_unix);
}

/* The removal of a tree of any depth. Every name that the system is given below the top is one
   name from an open directory, and two descriptors at most are open: a parent is opened again
   through "..", and must be the directory that was left. */

#define DIRECTORY_FLAGS (O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)

struct level {
  dev_t device;
  ino_t inode; /* the parent's */
  char name[256]; /* the child's, in that parent */
};

/* The directory [name] of [parent], unless something is mounted on it: then EXDEV. */
static int open_beneath(int parent, const char *name, uint64_t flags)
{
  struct open_how how = {
    .flags = flags,
    .resolve = RESOLVE_NO_XDEV | RESOLVE_NO_SYMLINKS | RESOLVE_BENEATH,
  };
  return (int)syscall(SYS_openat2, parent, name, &how, sizeof how);
}

/* A directory that its owner cannot list, search or write is given those rights, only once an
   open has shown that nothing is mounted on it: a mode given by the name would reach what is
   mounted there. */
static int open_directory(int parent, const char *name, const char **call)
{
  struct stat status;
  int error;

  *call = "openat2";
  int fd = open_beneath(parent, name, DIRECTORY_FLAGS);
  if (fd < 0) {
    if (errno != EACCES)
      return -1;
    int path = open_beneath(parent, name, O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (path < 0)
      return -1;
    close(path);
    *call = "fchmodat";
    if (fchmodat(parent, name, 0700, 0) != 0)
      return -1;
    *call = "openat2";
    return open_beneath(parent, name, DIRECTORY_FLAGS);
  }
  *call = "fstat";
  if (fstat(fd, &status) != 0)
    goto failed;
  *call = "fchmod";
  if ((status.st_mode & 0700) != 0700 && fchmod(fd, 0700) != 0)
    goto failed;
  return fd;

failed:
  error = errno;
  close(fd);
  errno = error;
  return -1;
}

/* The path of [name] in the directory at [depth]; NULL without memory. */
static char *describe(const char *parent, const char *top, const struct level *levels,
                      size_t depth, const char *name)
{
  size_t size = strlen(parent) + strlen(top) + strlen(name) + 3;
  for (size_t i = 0; i < depth; i++)
    size += strlen(levels[i].name) + 1;
  char *text = malloc(size);
  if (text == NULL)
    return NULL;
  char *end = stpcpy(text, parent);
  if (end[-1] != '/')
    *end++ = '/';
  end = stpcpy(end, top);
  if (name != top) {
    for (size_t i = 0; i < depth; i++) {
      *end++ = '/';
      end = stpcpy(end, levels[i].name);
    }
    *end++ = '/';
    stpcpy(end, name);
  }
  return text;
}

/* The removal of the tree [top] of the directory [parent]. 0, or -1 with errno set, the failed
   call in [*call] and, when it names a directory, its path in [*where], which the caller
   frees. */
static int remove_tree(const char *parent, const char *top, const char **call, char **where)
{
  struct level *levels = NULL;
  size_t depth = 0, capacity = 0;
  _Alignas(struct entry) char buffer[8192];
  struct stat status;
  int fd = -1, error;

  *where = NULL;
  *call = "openat";
  int above = openat(AT_FDCWD, parent, O_PATH | O_DIRECTORY | O_CLOEXEC);
  if (above < 0)
    return -1;
  fd = open_directory(above, top, call);
  if (fd < 0) {
    error = errno;
    *where = describe(parent, top, levels, 0, top);
    errno = error;
    goto failed;
  }
  for (;;) {
    long count = syscall(SYS_getdents64, fd, buffer, sizeof buffer);
    if (count < 0) {
      *call = "getdents64";
      goto failed;
    }
    if (count == 0) {
      if (depth == 0)
        break;
      *call = "openat";
      int up = openat(fd, "..", DIRECTORY_FLAGS);
      if (up < 0)
        goto failed;
      close(fd);
      fd = up;
      depth--;
      *call = "fstat";
      if (fstat(fd, &status) != 0)
        goto failed;
      if (status.st_dev != levels[depth].device || status.st_ino != levels[depth].inode) {
        *call = "a directory was moved during the removal";
        errno = ESTALE;
        goto failed;
      }
      *call = "unlinkat";
      if (unlinkat(fd, levels[depth].name, AT_REMOVEDIR) != 0)
        goto failed;
      continue;
    }
    for (long at = 0; at < count;) {
      const struct entry *entry = (const struct entry *)(const void *)(buffer + at);
      at += entry->length;
      if (strcmp(entry->name, ".") == 0 || strcmp(entry->name, "..") == 0)
        continue;
      *call = "fstatat";
      if (fstatat(fd, entry->name, &status, AT_SYMLINK_NOFOLLOW) != 0)
        goto failed;
      if (!S_ISDIR(status.st_mode)) {
        *call = "unlinkat";
        if (unlinkat(fd, entry->name, 0) != 0)
          goto failed;
        continue;
      }
      if (depth == capacity) {
        capacity = capacity == 0 ? 64 : 2 * capacity;
        struct level *grown = realloc(levels, capacity * sizeof *levels);
        *call = "realloc";
        if (grown == NULL)
          goto failed;
        levels = grown;
      }
      *call = "fstat";
      if (fstat(fd, &status) != 0)
        goto failed;
      levels[depth].device = status.st_dev;
      levels[depth].inode = status.st_ino;
      *call = "a name of more than 255 bytes";
      errno = ENAMETOOLONG;
      size_t length = strlen(entry->name);
      if (length >= sizeof levels[depth].name)
        goto failed;
      memcpy(levels[depth].name, entry->name, length + 1);
      int child = open_directory(fd, entry->name, call);
      if (child < 0) {
        error = errno;
        *where = describe(parent, top, levels, depth, entry->name);
        errno = error;
        goto failed;
      }
      close(fd);
      fd = child;
      depth++;
      break; /* the rest of this listing is read again on the way back */
    }
  }
  *call = "unlinkat";
  if (unlinkat(above, top, AT_REMOVEDIR) != 0)
    goto failed;
  close(fd);
  close(above);
  free(levels);
  return 0;

failed:
  error = errno;
  if (fd >= 0)
    close(fd);
  close(above);
  free(levels);
  errno = error;
  return -1;
}

/* A failure is a [Unix_error] of the error, the call and the path: the path of the directory
   that could not be opened, or "" when the failure is not of one. */
value hlab_testkit_remove(value parent, value name)
{
  CAMLparam2(parent, name);
  CAMLlocal1(path);
  const char *call;
  char *where;
  if (remove_tree(String_val(parent), String_val(name), &call, &where) != 0) {
    int error = errno;
    path = caml_copy_string(where != NULL ? where : "");
    free(where);
    caml_unix_error(error, call, path);
  }
  CAMLreturn(Val_unit);
}
