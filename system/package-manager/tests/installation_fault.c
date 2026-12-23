#include <caml/mlvalues.h>
#include <errno.h>
#include <stddef.h>
#include <string.h>

/* Fail the removal of the staging work directory, leaving all other removals alone. */
static int fail_work_removal;

int __real_rmdir(const char *path);

int __wrap_rmdir(const char *path) {
    const char *leaf = strrchr(path, '/');
    const char prefix[] = ".root.hlab-package-work.";
    leaf = leaf == NULL ? path : leaf + 1;
    if (fail_work_removal && strncmp(leaf, prefix, sizeof(prefix) - 1) == 0) {
        fail_work_removal = 0;
        errno = EACCES;
        return -1;
    }
    return __real_rmdir(path);
}

CAMLprim value installation_test_fail_work_removal(value enabled) {
    fail_work_removal = Bool_val(enabled);
    return Val_unit;
}
