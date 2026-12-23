#undef NDEBUG
#include <assert.h>
#include <caml/mlvalues.h>
#include <errno.h>
#include <stddef.h>
#include <string.h>
#include <sys/stat.h>

/* Fail the removal of the staging work directory, leaving all other removals alone. */
static int fail_work_removal;
static int create_late_root;

int __real_rmdir(const char *path);

int __wrap_rmdir(const char *path) {
    const char *leaf = strrchr(path, '/');
    const char prefix[] = ".root.hlab-package-work.";
    leaf = leaf == NULL ? path : leaf + 1;
    const int is_work = strncmp(leaf, prefix, sizeof(prefix) - 1) == 0;
    if (fail_work_removal && is_work) {
        fail_work_removal = 0;
        errno = EACCES;
        return -1;
    }
    int status = __real_rmdir(path);
    if (status == 0 && is_work && create_late_root) {
        /* Work removal follows the initial destination lookup and precedes publication.
           A separate creator wins here without a scheduler or filesystem timing race. */
        char root[4096];
        size_t parent_length = (size_t)(leaf - path);
        assert(parent_length + sizeof("root") <= sizeof(root));
        memcpy(root, path, parent_length);
        memcpy(root + parent_length, "root", sizeof("root"));
        int created = mkdir(root, 0700);
        assert(created == 0);
        create_late_root = 0;
    }
    return status;
}

CAMLprim value installation_test_fail_work_removal(value enabled) {
    fail_work_removal = Bool_val(enabled);
    return Val_unit;
}

CAMLprim value installation_test_create_late_root(value enabled) {
    create_late_root = Bool_val(enabled);
    return Val_unit;
}
