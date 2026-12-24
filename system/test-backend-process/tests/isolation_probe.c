#define _GNU_SOURCE
#include <errno.h>
#include <sched.h>
#include <stdlib.h>
#include <sys/mount.h>
#include <caml/mlvalues.h>

int __real_unshare(int flags);

/* strace counts independently in each tracee. During the unshare fault
 * case, the holder spends its first count on this extra, harmless call,
 * leaving its real setup call intact. The runner's explicit exec
 * environment does not carry the switch to the backend's helper. */
int __wrap_unshare(int flags)
{
    if ((flags & CLONE_NEWNS) == 0 && getenv("PROCESS_TEST_UNSHARE_INJECTION") != NULL) {
        if (__real_unshare(0) != -1 || errno != EIO) {
            errno = EINVAL;
            return -1;
        }
    }
    return __real_unshare(flags);
}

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
