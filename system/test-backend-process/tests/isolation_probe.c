#define _GNU_SOURCE
#include <errno.h>
#include <sys/mount.h>
#include <caml/mlvalues.h>

/* Attempt both operations against the command's own proc mount. */
CAMLprim value isolation_probe_mount_permissions(value unit)
{
    (void)unit;
    if (mount(NULL, "/proc", NULL, MS_REMOUNT | MS_RDONLY, NULL) != -1 || errno != EPERM)
        return Val_false;
    if (umount2("/proc", 0) != -1 || errno != EPERM)
        return Val_false;
    return Val_true;
}
