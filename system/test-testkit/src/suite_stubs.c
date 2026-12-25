/* The listing of a directory that reports every error, which the frame of a suite needs to
   remove its work directory. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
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
