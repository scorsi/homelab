#define _LARGEFILE64_SOURCE
#undef NDEBUG
#include <assert.h>
#include <caml/mlvalues.h>
#include <dirent.h>
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* Fail the removal of the staging work directory, leaving all other removals alone. */
static int fail_work_removal;
static int create_late_root;
enum cleanup_fault { NONE, RECREATE_WORK, BAD_LOOKUP, REPLACE_ACTIVE, SWAP_DIRECTORY, MOVE_AWAY };
static enum cleanup_fault after_work;
static enum cleanup_fault active_fault;
enum root_change { UNCHANGED, EXTRA_FILE, WRONG_FLAG, MISSING_FILE, SYMLINK, EMPTY_DIRECTORY };
static enum root_change root_change;

int __real_rmdir(const char *path);
int __real_lstat64(const char *path, struct stat64 *info);

/* The pinned OCaml Unix library uses the large-file lookup. */
int __wrap_lstat64(const char *path, struct stat64 *info) {
    const char *leaf = strrchr(path, '/');
    const char prefix[] = ".root.hlab-package-root.";
    leaf = leaf == NULL ? path : leaf + 1;
    if (strncmp(leaf, prefix, sizeof(prefix) - 1) == 0) {
        enum cleanup_fault fault = active_fault;
        active_fault = NONE;
        if (fault == BAD_LOOKUP) {
            errno = EIO;
            return -1;
        }
        if (fault == REPLACE_ACTIVE) {
            char replacement[4096];
            size_t parent_length = (size_t)(leaf - path);
            assert(parent_length + sizeof("displaced") <= sizeof(replacement));
            memcpy(replacement, path, parent_length);
            memcpy(replacement + parent_length, "displaced", sizeof("displaced"));
            assert(rename(path, replacement) == 0);
            assert(symlink("protected", path) == 0);
        }
    }
    return __real_lstat64(path, info);
}

/* `parent` ends with a slash. */
static void root_to_be(const char *parent, char *name, size_t capacity) {
    const char prefix[] = ".root.hlab-package-root.";
    DIR *entries = opendir(parent);
    assert(entries != NULL);
    name[0] = '\0';
    for (struct dirent *entry = readdir(entries); entry != NULL; entry = readdir(entries)) {
        if (strncmp(entry->d_name, prefix, sizeof(prefix) - 1) == 0) {
            int length = snprintf(name, capacity, "%s%s", parent, entry->d_name);
            assert(length > 0 && (size_t)length < capacity);
        }
    }
    assert(closedir(entries) == 0);
    assert(name[0] != '\0');
}

/* Another writer takes the name of the root to be before its removal starts: the directory
   that the command created is moved to "displaced", and, for a swap, a foreign directory
   holding a sentinel takes its place. */
static void take_staging_name(const char *parent, int swap) {
    char name[4096], aside[4096], sentinel[4096];
    root_to_be(parent, name, sizeof(name));
    int length = snprintf(aside, sizeof(aside), "%sdisplaced", parent);
    assert(length > 0 && (size_t)length < sizeof(aside));
    assert(rename(name, aside) == 0);
    if (swap) {
        length = snprintf(sentinel, sizeof(sentinel), "%s/sentinel", name);
        assert(length > 0 && (size_t)length < sizeof(sentinel));
        assert(mkdir(name, 0700) == 0);
        assert(mkdir(sentinel, 0700) == 0);
    }
}

/* The work directory is gone, and the root to be has yet to be compared. */
static void change_root(const char *work_path, size_t parent_length) {
    char parent[4096], root[4096], path[4096];
    assert(parent_length < sizeof(parent));
    memcpy(parent, work_path, parent_length);
    parent[parent_length] = '\0';
    root_to_be(parent, root, sizeof(root));
    const char *entry;
    switch (root_change) {
        case EXTRA_FILE: entry = "extra"; break;
        case WRONG_FLAG: entry = "hlab-app"; break;
        case MISSING_FILE: entry = "runtime"; break;
        case SYMLINK: entry = "link"; break;
        case EMPTY_DIRECTORY: entry = "empty"; break;
        default: assert(0); return;
    }
    int length = snprintf(path, sizeof(path), "%s/bin/%s", root, entry);
    assert(length > 0 && (size_t)length < sizeof(path));
    switch (root_change) {
        case EXTRA_FILE: {
            FILE *file = fopen(path, "w");
            assert(file != NULL);
            assert(fclose(file) == 0);
            break;
        }
        case WRONG_FLAG: assert(chmod(path, 0644) == 0); break;
        case MISSING_FILE: assert(unlink(path) == 0); break;
        case SYMLINK: assert(symlink("runtime", path) == 0); break;
        case EMPTY_DIRECTORY: assert(mkdir(path, 0700) == 0); break;
        default: assert(0);
    }
    root_change = UNCHANGED;
}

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
    if (status == 0 && is_work && root_change != UNCHANGED) {
        change_root(path, (size_t)(leaf - path));
    }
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
        if (after_work == RECREATE_WORK) {
            char sentinel[4096];
            int length = snprintf(sentinel, sizeof(sentinel), "%s/foreign", path);
            assert(length > 0 && (size_t)length < sizeof(sentinel));
            assert(mkdir(path, 0700) == 0);
            assert(mkdir(sentinel, 0700) == 0);
        } else if (after_work == SWAP_DIRECTORY || after_work == MOVE_AWAY) {
            root[parent_length] = '\0';
            take_staging_name(root, after_work == SWAP_DIRECTORY);
        } else {
            active_fault = after_work;
        }
        create_late_root = 0;
        after_work = NONE;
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

CAMLprim value installation_test_cleanup_fault(value fault) {
    after_work = (enum cleanup_fault)Int_val(fault);
    create_late_root = after_work != NONE;
    active_fault = NONE;
    return Val_unit;
}

CAMLprim value installation_test_alter_root_to_be(value fault) {
    root_change = (enum root_change)Int_val(fault);
    return Val_unit;
}
