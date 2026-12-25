/* The listing of a directory that reports every error, and the removal of the work directory,
   which the frame of a suite needs. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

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

value hlab_testkit_entries(value path)
{
  CAMLparam1(path);
  CAMLlocal3(list, name, cell);
  _Alignas(struct entry) char buffer[8192];
  int fd = open(String_val(path), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0)
    raise_error("open", errno);
  list = Val_emptylist;
  for (;;) {
    long count = syscall(SYS_getdents64, fd, buffer, sizeof buffer);
    if (count < 0) {
      int error = errno;
      close(fd);
      raise_error("getdents64", error);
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
    raise_error("close", errno);
  CAMLreturn(list);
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

/* A directory that its owner cannot list, search or write is first given those rights. */
static int open_directory(int parent, const char *name, const char **call)
{
  *call = "fchmodat";
  if (fchmodat(parent, name, 0700, 0) != 0)
    return -1;
  *call = "openat";
  return openat(parent, name, DIRECTORY_FLAGS);
}

/* 0, or -1 with the failed call in [*call] and errno set. */
static int remove_tree(const char *path, const char **call)
{
  struct level *levels = NULL;
  size_t depth = 0, capacity = 0;
  _Alignas(struct entry) char buffer[8192];
  struct stat status;
  int error;

  int fd = open_directory(AT_FDCWD, path, call);
  if (fd < 0)
    return -1;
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
      int parent = openat(fd, "..", DIRECTORY_FLAGS);
      if (parent < 0)
        goto failed;
      close(fd);
      fd = parent;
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
      if (child < 0)
        goto failed;
      close(fd);
      fd = child;
      depth++;
      break; /* the rest of this listing is read again on the way back */
    }
  }
  close(fd);
  free(levels);
  *call = "rmdir";
  return rmdir(path);

failed:
  error = errno;
  close(fd);
  free(levels);
  errno = error;
  return -1;
}

value hlab_testkit_remove(value path)
{
  CAMLparam1(path);
  const char *call;
  if (remove_tree(String_val(path), &call) != 0)
    raise_error(call, errno);
  CAMLreturn(Val_unit);
}
