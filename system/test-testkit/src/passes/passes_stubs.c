/* What the two cases of `passes` that mount need, and OCaml's library lacks: a user and a mount
   namespace of one's own, and a bind mount in it. The caller is a forked child with one thread,
   which executes the probe afterwards; the namespaces and the mount end with it. */

#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <unistd.h>

#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>

static void hlab_passes_write(const char *path, const char *text)
{
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0)
        caml_uerror("open", Nothing);
    if (write(fd, text, strlen(text)) != (ssize_t)strlen(text))
        caml_uerror("write", Nothing);
    if (close(fd) != 0)
        caml_uerror("close", Nothing);
}

CAMLprim value hlab_passes_private_bind(value source, value target)
{
    char uid_map[64], gid_map[64];
    unsigned int uid = (unsigned int)getuid(), gid = (unsigned int)getgid();

    if (unshare(CLONE_NEWUSER | CLONE_NEWNS) != 0)
        caml_uerror("unshare", Nothing);
    snprintf(uid_map, sizeof uid_map, "0 %u 1", uid);
    snprintf(gid_map, sizeof gid_map, "0 %u 1", gid);
    hlab_passes_write("/proc/self/setgroups", "deny");
    hlab_passes_write("/proc/self/uid_map", uid_map);
    hlab_passes_write("/proc/self/gid_map", gid_map);
    if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) != 0)
        caml_uerror("mount", Nothing);
    if (mount(String_val(source), String_val(target), NULL, MS_BIND, NULL) != 0)
        caml_uerror("mount", Nothing);
    return Val_unit;
}
