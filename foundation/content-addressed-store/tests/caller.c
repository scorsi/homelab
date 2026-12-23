#define _POSIX_C_SOURCE 200809L
#undef NDEBUG
#include "hlab-cas.h"

#include <assert.h>
#include <dirent.h>
#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define B(s) (const uint8_t *)(s), strlen(s)
#define COUNT(array) (sizeof(array) / sizeof((array)[0]))

typedef uint8_t wire_ref[HLAB_CAS_REF_SIZE];

/* The first three digests are the reference vectors in docs/canonical.md.
 * The empty tree's digest was computed from HCAS 02 01 00000000 with Zig's BLAKE3. */
static const char zero_digest[] = "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213";
static const char link_digest[] = "190099952ece0b6bad1253b39d413ec950901b2386ce9bf7ee04b74e62736862";
static const char node_digest[] = "c8f30573b34c4852fc7c7aa1f137eadf0c2863f2670036ced51098d85ef6ec8d";
static const char empty_tree_digest[] = "4032d48a41254d3a84fcb75bf4d7496dca7bf7fbd605814d1e3fc44cb351184f";
static const char *const kind_name[] = {NULL, "blob", "tree", "node"};
static const uint8_t symlink_tree_canonical[] = "HCAS\x02\x01\x01\0\0\0\x02\xffx\x03\x03\0../";
static const char nested_name[] = "a\"b\\\x0a\x1f\x20\x7e\x7f\x80\xff";

static void join(char *out, size_t size, const char *dir, const char *file) {
    int n = snprintf(out, size, "%s/%s", dir, file);
    assert(n > 0 && (size_t)n < size);
}

static void expect(int32_t status, int32_t code, hlab_cas_error **error, const char *contains) {
    const uint8_t *message;
    size_t n;
    char copy[1024];
    assert(status == code && *error && hlab_cas_error_code(*error) == code);
    hlab_cas_error_message(*error, &message, &n);
    assert(message && n > 0 && n < sizeof(copy));
    memcpy(copy, message, n);
    copy[n] = 0;
    if (contains) assert(strstr(copy, contains));
    hlab_cas_error_free(*error);
    *error = NULL;
}

static void check_file(const char *path, const uint8_t *expected, size_t size) {
    uint8_t actual[32];
    FILE *f = fopen(path, "rb");
    assert(f && size < sizeof(actual));
    assert(fread(actual, 1, sizeof(actual), f) == size);
    assert(!ferror(f) && !fclose(f));
    assert(!memcmp(actual, expected, size));
}

static void digest_hex(char hex[HLAB_CAS_DIGEST_SIZE * 2 + 1], const uint8_t digest[HLAB_CAS_DIGEST_SIZE]) {
    for (unsigned i = 0; i < HLAB_CAS_DIGEST_SIZE; ++i) sprintf(hex + i * 2, "%02x", (unsigned)digest[i]);
}

static void make_ref(wire_ref ref, uint8_t kind, uint64_t size, const char *digest) {
    ref[0] = kind;
    for (size_t i = 1; i < 9; ++i) {
        ref[i] = (uint8_t)size;
        size >>= 8;
    }
    ref[9] = 1;
    assert(strlen(digest) == 64);
    for (size_t i = 0; i < HLAB_CAS_DIGEST_SIZE; ++i) {
        unsigned byte;
        assert(sscanf(digest + 2 * i, "%2x", &byte) == 1);
        ref[10 + i] = (uint8_t)byte;
    }
}

static void object_path(char *path, size_t capacity, const char *root, const wire_ref ref) {
    char hex[65];
    digest_hex(hex, ref + 10);
    int n = snprintf(path, capacity, "%s/objects/%s/%.2s/b3:%s", root, kind_name[ref[0]], hex, hex);
    assert(n > 0 && (size_t)n < capacity);
}

static void object_suffix(char *suffix, size_t capacity, int32_t code, const wire_ref ref, const char *at) {
    char hex[65];
    uint64_t size = 0;
    for (size_t i = 8; i > 0; --i) size = (size << 8) | ref[i];
    digest_hex(hex, ref + 10);
    const char *what = code == HLAB_CAS_ERR_MISSING ? "missing" : "corrupt";
    int n = snprintf(suffix, capacity, "%s %s,%" PRIu64 ",b3:%s%s",
                     what, kind_name[ref[0]], size, hex, at);
    assert(n > 0 && (size_t)n < capacity);
}

static void expect_case(int32_t status, int32_t code, hlab_cas_error **error, const char *suffix,
                        const char *test, int line) {
    if (!*error) fprintf(stderr, "line %d, %s: no error object (status %d)\n", line, test, status);
    assert(*error);
    int32_t reported = hlab_cas_error_code(*error);
    const uint8_t *message;
    size_t len;
    hlab_cas_error_message(*error, &message, &len);
    assert(message && len > 0);
    size_t end = suffix ? strlen(suffix) : 0;
    int suffix_matches = !suffix || (end <= len && !memcmp(message + len - end, suffix, end));
    if (status != code || reported != code || !suffix_matches) {
        fprintf(stderr, "line %d, %s: expected code %d%s%s; got %d (error %d): %.*s\n",
                line, test, code, suffix ? ", suffix " : "", suffix ? suffix : "",
                status, reported, (int)len, (const char *)message);
    }
    assert(status == code);
    assert(reported == code);
    assert(suffix_matches);
    hlab_cas_error_free(*error);
    *error = NULL;
}

#define CASE(call, code, suffix) expect_case((call), (code), &error, (suffix), #call, __LINE__)
#define INVALID(call) CASE(call, HLAB_CAS_ERR_INVALID, NULL)
#define REF_ERROR(call, code, suffix) do {                       \
    CASE(call, code, suffix);                                    \
    assert(!memcmp(ref_out, ref_sentinel, sizeof(ref_out)));     \
} while (0)
#define BYTES_ERROR(call, code, suffix) do {                     \
    CASE(call, code, suffix);                                    \
    assert(refs_out == refs_sentinel);                           \
    assert(payload_out == payload_sentinel);                     \
} while (0)

static const uint8_t ref_sentinel[] =
    "\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5"
    "\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5"
    "\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5\xa5";
static max_align_t bytes_markers[2];
#define refs_sentinel ((hlab_cas_bytes *)(void *)&bytes_markers[0])
#define payload_sentinel ((hlab_cas_bytes *)(void *)&bytes_markers[1])

static void check_bytes(hlab_cas_bytes *bytes, const void *expected, size_t expected_len) {
    const uint8_t *data = NULL;
    size_t len = SIZE_MAX;
    assert(bytes);
    hlab_cas_bytes_data(bytes, &data, &len);
    assert(data);
    assert(len == expected_len);
    if (len) assert(!memcmp(data, expected, len));
    hlab_cas_bytes_free(bytes);
}

static void check_absent(const char *path) {
    struct stat st;
    assert(lstat(path, &st) == -1);
    assert(errno == ENOENT);
}

static void check_mode(const char *path, mode_t mode, int directory) {
    struct stat st;
    assert(!lstat(path, &st));
    assert(directory ? S_ISDIR(st.st_mode) : S_ISREG(st.st_mode));
    assert((st.st_mode & 07777) == mode);
}

static void check_empty_directory(const char *path) {
    DIR *dir = opendir(path);
    assert(dir);
    struct dirent *entry;
    errno = 0;
    while ((entry = readdir(dir))) {
        assert(!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, ".."));
    }
    assert(!errno);
    assert(!closedir(dir));
}

static void write_file(const char *path, const void *data, size_t len) {
    FILE *f = fopen(path, "wb");
    assert(f);
    assert(fwrite(data, 1, len, f) == len);
    assert(!fclose(f));
}

/* Changing the first byte after the five-byte storage header breaks the digest. */
static void corrupt_object(const char *path, uint8_t byte) {
    FILE *f = fopen(path, "r+b");
    assert(f);
    assert(!fseek(f, 5, SEEK_SET));
    assert(fputc(byte, f) == byte);
    assert(!fclose(f));
}

static void check_buffer_hash(void) {
    uint8_t digest[HLAB_CAS_DIGEST_SIZE], sentinel[HLAB_CAS_DIGEST_SIZE], zero = 0;
    char hex[HLAB_CAS_DIGEST_SIZE * 2 + 1];
    hlab_cas_error *error = NULL;
    memset(sentinel, 0xa5, sizeof(sentinel));
    memcpy(digest, sentinel, sizeof(digest));
    const int32_t invalid = HLAB_CAS_ERR_INVALID;
    expect(hlab_cas_blake3(NULL, 1, digest, &error), invalid, &error, "invalid argument");
    assert(!memcmp(digest, sentinel, sizeof(digest)));
    assert(hlab_cas_blake3(NULL, 1, digest, NULL) == invalid);
    assert(!memcmp(digest, sentinel, sizeof(digest)));

    int32_t status = hlab_cas_blake3(&zero, 1, NULL, &error);
    assert(status == invalid && error);
    hlab_cas_error *retained = error;
    /* Official BLAKE3 vectors for the empty input and one zero byte. */
    assert(hlab_cas_blake3(NULL, 0, digest, &error) == HLAB_CAS_OK && error == retained);
    digest_hex(hex, digest);
    assert(!strcmp(hex, "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262"));
    expect(status, invalid, &error, "invalid argument");

    assert(hlab_cas_blake3(&zero, 1, digest, NULL) == HLAB_CAS_OK);
    digest_hex(hex, digest);
    assert(!strcmp(hex, zero_digest));
}

static hlab_cas_tree_entry entry(const char *name, uint8_t type, const uint8_t *ref) {
    return (hlab_cas_tree_entry){.name = (const uint8_t *)name, .name_len = strlen(name), .ref = ref, .type = type};
}

static hlab_cas_tree_entry link_entry(const char *name, const char *target) {
    hlab_cas_tree_entry link = entry(name, HLAB_CAS_ENTRY_SYMLINK, NULL);
    link.target = (const uint8_t *)target;
    link.target_len = strlen(target);
    return link;
}

static const hlab_cas_tree_entry *tree_entries(const hlab_cas_tree *tree, size_t expected_count) {
    const hlab_cas_tree_entry *entries = NULL;
    size_t count = SIZE_MAX;
    hlab_cas_tree_entries(tree, &entries, &count);
    assert(entries && (uintptr_t)entries % _Alignof(hlab_cas_tree_entry) == 0);
    assert(count == expected_count);
    return entries;
}

static void check_tree_entry(const hlab_cas_tree_entry *actual, const hlab_cas_tree_entry *expected) {
    assert(actual->name && actual->name_len == expected->name_len);
    assert(!memcmp(actual->name, expected->name, actual->name_len));
    assert(actual->type == expected->type);
    if (expected->ref) {
        assert(actual->ref && !memcmp(actual->ref, expected->ref, HLAB_CAS_REF_SIZE));
    } else {
        assert(!actual->ref);
    }
    assert(actual->target_len == expected->target_len);
    if (expected->target) {
        assert(actual->target && !memcmp(actual->target, expected->target, actual->target_len));
    } else {
        assert(!actual->target);
    }
}

static void check_shallow_read(hlab_cas_store *store, const wire_ref ref,
                               const hlab_cas_tree_entry *expected, size_t count) {
    hlab_cas_tree *tree = NULL;
    assert(hlab_cas_read_tree(store, ref, &tree, NULL) == HLAB_CAS_OK && tree);
    const hlab_cas_tree_entry *entries = tree_entries(tree, count);
    for (size_t i = 0; i < count; ++i) check_tree_entry(&entries[i], &expected[i]);
    hlab_cas_tree_free(tree);
}

static void check_read_tree_success(hlab_cas_store *store, const wire_ref empty, const wire_ref link,
                                    const wire_ref mixed, const hlab_cas_tree_entry *sorted, size_t count,
                                    hlab_cas_error **error) {
    check_shallow_read(store, empty, NULL, 0);
    hlab_cas_tree_entry symlink = link_entry("\xffx", "../");
    symlink.type = 3;
    check_shallow_read(store, link, &symlink, 1);

    hlab_cas_error *retained = *error;
    const uint8_t *message;
    size_t len;
    uint8_t saved[1024];
    hlab_cas_error_message(retained, &message, &len);
    assert(message && len > 0 && len <= sizeof(saved));
    memcpy(saved, message, len);
    int32_t code = hlab_cas_error_code(retained);

    hlab_cas_tree *tree = NULL;
    assert(hlab_cas_read_tree(store, mixed, &tree, error) == HLAB_CAS_OK && tree);
    assert(*error == retained && hlab_cas_error_code(retained) == code);
    size_t after_len;
    hlab_cas_error_message(retained, &message, &after_len);
    assert(message && after_len == len && !memcmp(message, saved, len));

    const hlab_cas_tree_entry *entries = tree_entries(tree, count);
    for (size_t i = 0; i < count; ++i) check_tree_entry(&entries[i], &sorted[i]);
    assert(tree_entries(tree, count) == entries);
    size_t only_count = SIZE_MAX;
    hlab_cas_tree_entries(tree, NULL, &only_count);
    assert(only_count == count);
    const hlab_cas_tree_entry *only_entries = NULL;
    hlab_cas_tree_entries(tree, &only_entries, NULL);
    assert(only_entries == entries);
    hlab_cas_tree_entries(tree, NULL, NULL);

    wire_ref republished;
    assert(hlab_cas_put_tree(store, entries, count, republished, NULL) == HLAB_CAS_OK);
    assert(!memcmp(republished, mixed, sizeof(republished)));
    hlab_cas_tree_free(tree);
    tree_entries(NULL, 0);
    hlab_cas_tree_free(NULL);
}

static void check_read_tree_invalid(hlab_cas_store *store, const wire_ref tree, const wire_ref blob,
                                    const wire_ref node, const wire_ref tree_as_blob) {
    wire_ref bad_kind, bad_algorithm;
    memcpy(bad_kind, tree, sizeof(bad_kind));
    memcpy(bad_algorithm, tree, sizeof(bad_algorithm));
    bad_kind[0] = 4;
    bad_algorithm[9] = 2;
    max_align_t marker;
    hlab_cas_tree *sentinel = (hlab_cas_tree *)(void *)&marker;
    hlab_cas_tree *out = sentinel;
    const struct {
        const char *label;
        hlab_cas_store *store;
        const uint8_t *ref;
        hlab_cas_tree **out;
    } cases[] = {
        {"NULL store", NULL, tree, &out},
        {"NULL out_tree", store, tree, NULL},
        {"NULL reference", store, NULL, &out},
        {"unknown kind", store, bad_kind, &out},
        {"unknown algorithm", store, bad_algorithm, &out},
        {"blob reference", store, blob, &out},
        {"node reference", store, node, &out},
        {"blob reference with a tree digest", store, tree_as_blob, &out},
    };
    for (size_t i = 0; i < COUNT(cases); ++i) {
        hlab_cas_error *error = NULL;
        int32_t status = hlab_cas_read_tree(cases[i].store, cases[i].ref, cases[i].out, &error);
        expect_case(status, HLAB_CAS_ERR_INVALID, &error, NULL, cases[i].label, __LINE__);
        assert(out == sentinel);
        assert(hlab_cas_read_tree(cases[i].store, cases[i].ref, cases[i].out, NULL) == HLAB_CAS_ERR_INVALID);
        assert(out == sentinel);
    }
}

static void check_permissions(const char *work, hlab_cas_store *store, const wire_ref tree,
                              uint8_t writable, hlab_cas_error **error) {
    char paths[4][4096], link[4096], target[32];
    join(paths[0], sizeof(paths[0]), work, writable ? "writable" : "read-only");
    join(paths[1], sizeof(paths[1]), paths[0], "child");
    join(paths[2], sizeof(paths[2]), paths[0], "a");
    join(paths[3], sizeof(paths[3]), paths[0], "\x80");
    /* Mask all bits that the result must nevertheless have. The private
     * staging directories must still be usable while they are populated. */
    mode_t previous_umask = umask(0777);
    hlab_cas_error *retained = *error;
    int32_t status = hlab_cas_materialize_tree(store, tree, B(paths[0]), writable, error);
    umask(previous_umask);

    /* Record the original modes before restoring owner write permission.
     * The runner must be able to clean the action even if an assertion fails. */
    struct stat stats[COUNT(paths)];
    int stat_status[COUNT(paths)], chmod_status[COUNT(paths)] = {0};
    for (size_t i = 0; i < COUNT(paths); ++i) {
        stat_status[i] = lstat(paths[i], &stats[i]);
        if (stat_status[i] == 0 && (S_ISDIR(stats[i].st_mode) || S_ISREG(stats[i].st_mode))) {
            chmod_status[i] = chmod(paths[i], (stats[i].st_mode & 07777) | S_IWUSR);
        }
    }

    assert(status == HLAB_CAS_OK);
    assert(*error == retained);
    mode_t executable = writable ? 0755 : 0555;
    const mode_t expected[] = {executable, executable, writable ? 0644 : 0444, executable};
    for (size_t i = 0; i < COUNT(paths); ++i) {
        assert(stat_status[i] == 0);
        assert(chmod_status[i] == 0);
        assert(i < 2 ? S_ISDIR(stats[i].st_mode) : S_ISREG(stats[i].st_mode));
        assert((stats[i].st_mode & 07777) == expected[i]);
    }
    check_empty_directory(paths[1]);
    check_file(paths[2], (const uint8_t *)"\0", 1);
    check_file(paths[3], (const uint8_t *)"", 0);
    join(link, sizeof(link), paths[0], "\xffx");
    assert(readlink(link, target, sizeof(target)) == 12);
    assert(!memcmp(target, "missing-link", 12));
    join(link, sizeof(link), paths[0], "missing-link");
    check_absent(link);
}

static void check_abi_success(hlab_cas_store *store, const char *work) {
    wire_ref zero, empty_blob, link_tree, single_node, empty_tree, tree, root, ref_out;
    char source[4096], dest[4096];
    hlab_cas_error *error = NULL;
    hlab_cas_bytes *refs_out, *payload_out;
    make_ref(zero, 1, 1, zero_digest);
    make_ref(empty_blob, 1, 0, "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262");
    make_ref(link_tree, 2, 19, link_digest);
    make_ref(single_node, 3, 58, node_digest);
    make_ref(empty_tree, 2, 10, empty_tree_digest);

    assert(hlab_cas_closure(store, empty_blob, &refs_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, empty_blob, sizeof(empty_blob));
    join(dest, sizeof(dest), work, "missing-blob");
    char suffix[128];
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, empty_blob, "");
    CASE(hlab_cas_materialize_blob(store, empty_blob, B(dest), 0, &error), HLAB_CAS_ERR_MISSING, suffix);
    check_absent(dest);
    unsigned char present = 23;
    assert(hlab_cas_contains(store, empty_blob, &present, NULL) == HLAB_CAS_OK);
    assert(present == 0);

    join(source, sizeof(source), work, "vector-empty");
    write_file(source, "", 0);
    assert(hlab_cas_put_file(store, B(source), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, empty_blob, sizeof(ref_out)));
    join(source, sizeof(source), work, "vector-zero");
    write_file(source, "\0", 1);
    assert(hlab_cas_put_file(store, B(source), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, zero, sizeof(ref_out)));

    int32_t status = hlab_cas_put_tree(store, NULL, 1, ref_out, &error);
    assert(status == HLAB_CAS_ERR_INVALID);
    assert(error);
    hlab_cas_error *retained = error;
    assert(hlab_cas_put_tree(store, NULL, 0, ref_out, &error) == HLAB_CAS_OK);
    assert(error == retained);
    assert(!memcmp(ref_out, empty_tree, sizeof(ref_out)));
    hlab_cas_tree_entry link = link_entry("\xffx", "../");
    assert(hlab_cas_put_tree(store, &link, 1, ref_out, &error) == HLAB_CAS_OK);
    assert(error == retained);
    assert(!memcmp(ref_out, link_tree, sizeof(ref_out)));
    const uint8_t payload[] = {0xff, 0};
    assert(hlab_cas_put_node(store, zero, 1, payload, sizeof(payload), ref_out, &error) == HLAB_CAS_OK);
    assert(error == retained);
    assert(!memcmp(ref_out, single_node, sizeof(ref_out)));
    assert(hlab_cas_put_node(store, zero, 1, payload, sizeof(payload), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, single_node, sizeof(ref_out)));
    assert(hlab_cas_read_node(store, single_node, &refs_out, &payload_out, &error) == HLAB_CAS_OK);
    assert(error == retained);
    check_bytes(refs_out, zero, sizeof(zero));
    check_bytes(payload_out, payload, sizeof(payload));

    hlab_cas_tree_entry entries[] = {
        link_entry("\xffx", "missing-link"),
        entry("\x80", HLAB_CAS_ENTRY_EXECUTABLE, empty_blob),
        entry("child", HLAB_CAS_ENTRY_DIRECTORY, empty_tree),
        entry("a", HLAB_CAS_ENTRY_FILE, zero),
    };
    assert(hlab_cas_put_tree(store, entries, COUNT(entries), tree, &error) == HLAB_CAS_OK);
    assert(error == retained);
    hlab_cas_tree_entry sorted[] = {entries[3], entries[2], entries[1], entries[0]};
    check_read_tree_success(store, empty_tree, link_tree, tree, sorted, COUNT(sorted), &error);
    assert(hlab_cas_put_tree(store, sorted, COUNT(sorted), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, tree, sizeof(ref_out)));
    wire_ref tree_closure[4];
    memcpy(tree_closure[0], tree, sizeof(tree));
    memcpy(tree_closure[1], zero, sizeof(zero));
    memcpy(tree_closure[2], empty_tree, sizeof(empty_tree));
    memcpy(tree_closure[3], empty_blob, sizeof(empty_blob));
    assert(hlab_cas_closure(store, tree, &refs_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, tree_closure, sizeof(tree_closure));

    /* The node's direct children are visited before the tree's children,
     * and empty_blob is shared, both by the node and by the tree. The
     * payload is itself a wire reference, but closure must not follow it. */
    wire_ref refs[3], expected[5];
    memcpy(refs[0], tree, sizeof(tree));
    memcpy(refs[1], empty_blob, sizeof(empty_blob));
    memcpy(refs[2], empty_blob, sizeof(empty_blob));
    assert(hlab_cas_put_node(store, refs[0], COUNT(refs), single_node, sizeof(single_node), root, &error) == HLAB_CAS_OK);
    assert(error == retained);
    assert(hlab_cas_read_node(store, root, &refs_out, &payload_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, refs, sizeof(refs));
    check_bytes(payload_out, single_node, sizeof(single_node));
    memcpy(expected[0], root, sizeof(root));
    memcpy(expected[1], tree, sizeof(tree));
    memcpy(expected[2], empty_blob, sizeof(empty_blob));
    memcpy(expected[3], zero, sizeof(zero));
    memcpy(expected[4], empty_tree, sizeof(empty_tree));
    assert(hlab_cas_closure(store, root, &refs_out, &error) == HLAB_CAS_OK);
    assert(error == retained);
    check_bytes(refs_out, expected, sizeof(expected));

    /* A blob containing the exact canonical tree bytes has the same size
     * and digest as the tree. Closure distinguishes the two kinds. */
    wire_ref typed[2], typed_closure[3];
    memcpy(typed[0], link_tree, sizeof(link_tree));
    make_ref(typed[1], 1, 19, link_digest);
    join(source, sizeof(source), work, "tree-as-blob");
    write_file(source, symlink_tree_canonical, sizeof(symlink_tree_canonical) - 1);
    assert(hlab_cas_put_file(store, B(source), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, typed[1], sizeof(ref_out)));
    assert(hlab_cas_put_node(store, typed[0], COUNT(typed), NULL, 0, typed_closure[0], NULL) == HLAB_CAS_OK);
    memcpy(typed_closure + 1, typed, sizeof(typed));
    assert(hlab_cas_closure(store, typed_closure[0], &refs_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, typed_closure, sizeof(typed_closure));
    check_read_tree_invalid(store, link_tree, zero, single_node, typed[1]);

    assert(hlab_cas_put_node(store, NULL, 0, NULL, 0, ref_out, &error) == HLAB_CAS_OK);
    assert(error == retained);
    assert(hlab_cas_read_node(store, ref_out, &refs_out, &payload_out, &error) == HLAB_CAS_OK);
    assert(error == retained);
    assert(refs_out != payload_out);
    size_t len = SIZE_MAX;
    const uint8_t *data = NULL;
    hlab_cas_bytes_data(refs_out, NULL, &len);
    assert(len == 0);
    hlab_cas_bytes_data(refs_out, &data, NULL);
    assert(data);
    hlab_cas_bytes_data(refs_out, NULL, NULL);
    check_bytes(refs_out, NULL, 0);
    check_bytes(payload_out, NULL, 0);
    len = SIZE_MAX;
    data = NULL;
    hlab_cas_bytes_data(NULL, &data, &len);
    assert(data);
    assert(len == 0);
    hlab_cas_bytes_data(NULL, NULL, NULL);
    hlab_cas_bytes_free(NULL);

    check_permissions(work, store, tree, 0, &error);
    check_permissions(work, store, tree, 1, &error);
    join(dest, sizeof(dest), work, "empty-tree");
    assert(hlab_cas_materialize_tree(store, empty_tree, B(dest), 1, NULL) == HLAB_CAS_OK);
    check_mode(dest, 0755, 1);
    check_empty_directory(dest);
    expect_case(status, HLAB_CAS_ERR_INVALID, &error, NULL, "retained error on success", __LINE__);
}

static void check_bad_entry(hlab_cas_store *store, hlab_cas_tree_entry bad, const char *description) {
    wire_ref ref_out;
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));
    hlab_cas_error *error = NULL;
    int32_t status = hlab_cas_put_tree(store, &bad, 1, ref_out, &error);
    expect_case(status, HLAB_CAS_ERR_INVALID, &error, NULL, description, __LINE__);
    assert(!memcmp(ref_out, ref_sentinel, sizeof(ref_out)));
}

static void check_tree_limit(hlab_cas_store *store) {
    /* Supply otherwise valid entries on both sides of the limit. Symlinks
     * need no dependency reads, and six hex digits give distinct names. */
    const size_t limit = 1048576, count = limit + 1;
    uint8_t (*names)[6] = malloc(count * sizeof(*names));
    hlab_cas_tree_entry *entries = malloc(count * sizeof(*entries));
    assert(names && entries);
    const char digits[] = "0123456789abcdef";
    for (size_t i = 0; i < count; ++i) {
        for (size_t j = 0; j < sizeof(names[i]); ++j) {
            names[i][j] = (uint8_t)digits[(i >> ((sizeof(names[i]) - 1 - j) * 4)) & 15];
        }
        entries[i] = link_entry("unused", ".");
        entries[i].name = names[i];
        entries[i].name_len = sizeof(names[i]);
    }
    hlab_cas_error *error = NULL;
    wire_ref ref_out;
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));
    REF_ERROR(hlab_cas_put_tree(store, entries, count, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    assert(hlab_cas_put_tree(store, entries, limit, ref_out, NULL) == HLAB_CAS_OK);
    free(entries);
    free(names);
    uint8_t present = 23;
    assert(ref_out[0] == 2);
    assert(hlab_cas_contains(store, ref_out, &present, NULL) == HLAB_CAS_OK);
    assert(present == 1);
    hlab_cas_tree *tree = NULL;
    assert(hlab_cas_read_tree(store, ref_out, &tree, NULL) == HLAB_CAS_OK && tree);
    const hlab_cas_tree_entry *read = tree_entries(tree, limit);
    hlab_cas_tree_entry first = link_entry("000000", "."), last = link_entry("0fffff", ".");
    check_tree_entry(&read[0], &first);
    check_tree_entry(&read[limit - 1], &last);
    hlab_cas_tree_free(tree);
}

static void check_node_limit(hlab_cas_store *store) {
    const size_t limit = 65536, count = limit + 1;
    hlab_cas_error *error = NULL;
    hlab_cas_bytes *refs_out, *payload_out;
    wire_ref zero, ref_out;
    make_ref(zero, 1, 1, zero_digest);
    wire_ref *refs = malloc(count * sizeof(*refs));
    assert(refs);
    for (size_t i = 0; i < count; ++i) memcpy(refs[i], zero, sizeof(zero));
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));
    REF_ERROR(hlab_cas_put_node(store, refs[0], count, NULL, 0, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    assert(hlab_cas_put_node(store, refs[0], limit, NULL, 0, ref_out, NULL) == HLAB_CAS_OK);
    assert(hlab_cas_read_node(store, ref_out, &refs_out, &payload_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, refs, limit * sizeof(*refs));
    check_bytes(payload_out, NULL, 0);
    free(refs);
}

static void check_oversized_arguments(hlab_cas_store *store) {
    /* A readable input fits, but copying its full 32 MiB cannot fit under
     * 48 MiB. Reject invalid lengths before a copy can fail with MEMORY. */
    pid_t pid = fork();
    assert(pid >= 0);
    if (pid == 0) {
        const size_t size = 32u << 20;
        uint8_t *input = malloc(size);
        assert(input);
        memset(input, 'a', size);
        struct rlimit limit;
        assert(!getrlimit(RLIMIT_AS, &limit));
        limit.rlim_cur = 48u << 20;
        assert(!setrlimit(RLIMIT_AS, &limit));

        wire_ref out[4], zero;
        for (size_t i = 0; i < COUNT(out); ++i) memcpy(out[i], ref_sentinel, sizeof(out[i]));
        hlab_cas_tree_entry bad = link_entry("a", "target");
        bad.name = input;
        bad.name_len = size;
        int32_t name = hlab_cas_put_tree(store, &bad, 1, out[0], NULL);
        bad.name_len = 1;
        bad.target = input;
        bad.target_len = size;
        int32_t target = hlab_cas_put_tree(store, &bad, 1, out[1], NULL);
        int32_t payload = hlab_cas_put_node(store, NULL, 0, input, size, out[2], NULL);
        make_ref(zero, 1, 1, zero_digest);
        size_t count = size / sizeof(zero);
        for (size_t i = 0; i < count; ++i) memcpy(input + i * sizeof(zero), zero, sizeof(zero));
        int32_t refs = hlab_cas_put_node(store, input, count, NULL, 0, out[3], NULL);
        free(input);

        const char *fields[] = {"tree name", "symlink target", "node payload", "node reference count"};
        int32_t statuses[] = {name, target, payload, refs};
        int invalid = 1;
        for (size_t i = 0; i < COUNT(statuses); ++i) {
            if (statuses[i] != HLAB_CAS_ERR_INVALID) {
                fprintf(stderr, "oversized %s under RLIMIT_AS: expected INVALID, got %d\n", fields[i], statuses[i]);
                invalid = 0;
            }
            assert(!memcmp(out[i], ref_sentinel, sizeof(out[i])));
        }
        _exit(invalid ? EXIT_SUCCESS : EXIT_FAILURE);
    }

    int status;
    assert(waitpid(pid, &status, 0) == pid);
    assert(WIFEXITED(status));
    assert(WEXITSTATUS(status) == 0);
}

static void check_invalid_tree(hlab_cas_store *store) {
    hlab_cas_error *error = NULL;
    wire_ref zero, missing, tree, node, bad_kind, bad_algorithm, ref_out;
    make_ref(zero, 1, 1, zero_digest);
    make_ref(missing, 1, 1, "0000000000000000000000000000000000000000000000000000000000000000");
    make_ref(tree, 2, 10, empty_tree_digest);
    make_ref(node, 3, 58, node_digest);
    memcpy(bad_kind, zero, sizeof(zero));
    memcpy(bad_algorithm, zero, sizeof(zero));
    bad_kind[0] = 4;
    bad_algorithm[9] = 2;
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));

    REF_ERROR(hlab_cas_put_tree(NULL, NULL, 0, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    REF_ERROR(hlab_cas_put_tree(store, NULL, 1, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    INVALID(hlab_cas_put_tree(store, NULL, 0, NULL, &error));
    assert(hlab_cas_put_tree(store, NULL, 1, ref_out, NULL) == HLAB_CAS_ERR_INVALID);
    assert(!memcmp(ref_out, ref_sentinel, sizeof(ref_out)));

    hlab_cas_tree_entry invalid[] = {
        entry("", HLAB_CAS_ENTRY_FILE, zero),
        entry(".", HLAB_CAS_ENTRY_FILE, zero),
        entry("..", HLAB_CAS_ENTRY_FILE, zero),
        entry("a/b", HLAB_CAS_ENTRY_FILE, zero),
        {.name = (const uint8_t *)"a\0b", .name_len = 3, .ref = zero, .type = HLAB_CAS_ENTRY_FILE},
        {.name = NULL, .name_len = 1, .ref = zero, .type = HLAB_CAS_ENTRY_FILE},
        entry("f", 4, zero),
        entry("f", HLAB_CAS_ENTRY_FILE, NULL),
        entry("f", HLAB_CAS_ENTRY_EXECUTABLE, NULL),
        entry("f", HLAB_CAS_ENTRY_DIRECTORY, NULL),
        entry("f", HLAB_CAS_ENTRY_FILE, tree),
        entry("f", HLAB_CAS_ENTRY_FILE, node),
        entry("f", HLAB_CAS_ENTRY_EXECUTABLE, tree),
        entry("f", HLAB_CAS_ENTRY_EXECUTABLE, node),
        entry("f", HLAB_CAS_ENTRY_DIRECTORY, node),
        entry("f", HLAB_CAS_ENTRY_DIRECTORY, zero),
        entry("f", HLAB_CAS_ENTRY_FILE, bad_kind),
        entry("f", HLAB_CAS_ENTRY_FILE, bad_algorithm),
        link_entry("f", ""),
        {.name = (const uint8_t *)"f", .name_len = 1, .type = HLAB_CAS_ENTRY_SYMLINK},
        {.name = (const uint8_t *)"f", .name_len = 1, .type = HLAB_CAS_ENTRY_SYMLINK, .target_len = 1},
        {.name = (const uint8_t *)"f", .name_len = 1, .type = HLAB_CAS_ENTRY_SYMLINK,
         .target = (const uint8_t *)"a\0b", .target_len = 3},
    };
    const char *description[] = {
        "empty name", "dot name", "dot-dot name", "slash in name", "NUL in name", "NULL name",
        "unknown entry type", "NULL file reference", "NULL executable reference", "NULL directory reference",
        "tree reference in file", "node reference in file", "tree reference in executable",
        "node reference in executable", "node reference in directory", "blob reference in directory",
        "unknown entry reference kind", "unknown entry reference algorithm",
        "empty symlink target", "NULL empty symlink target", "NULL symlink target", "NUL in symlink target",
    };
    assert(COUNT(invalid) == COUNT(description));
    for (size_t i = 0; i < COUNT(invalid); ++i) check_bad_entry(store, invalid[i], description[i]);

    char name[257], target[4097];
    memset(name, 'n', sizeof(name) - 1);
    name[sizeof(name) - 1] = 0;
    memset(target, 't', sizeof(target) - 1);
    target[sizeof(target) - 1] = 0;
    check_bad_entry(store, entry(name, HLAB_CAS_ENTRY_FILE, zero), "256-byte name");
    check_bad_entry(store, link_entry("f", target), "4096-byte symlink target");
    name[255] = 0;
    target[4095] = 0;
    hlab_cas_tree_entry limit = link_entry(name, target);
    wire_ref limit_ref;
    assert(hlab_cas_put_tree(store, &limit, 1, limit_ref, NULL) == HLAB_CAS_OK);
    hlab_cas_tree_entry field = link_entry("f", "target");
    field.ref = zero;
    check_bad_entry(store, field, "symlink with reference");
    const uint8_t *typed_refs[] = {zero, zero, tree};
    for (uint8_t type = HLAB_CAS_ENTRY_FILE; type <= HLAB_CAS_ENTRY_DIRECTORY; ++type) {
        field = entry("f", type, typed_refs[type]);
        field.target = (const uint8_t *)"";
        const char *bad_target[] = {"file with target", "executable with target", "directory with target"};
        check_bad_entry(store, field, bad_target[type]);
        field.target = NULL;
        field.target_len = 1;
        const char *bad_len[] = {"file with target length", "executable with target length", "directory with target length"};
        check_bad_entry(store, field, bad_len[type]);
    }

    hlab_cas_tree_entry duplicate[] = {entry("same", HLAB_CAS_ENTRY_FILE, zero), link_entry("same", "target")};
    REF_ERROR(hlab_cas_put_tree(store, duplicate, COUNT(duplicate), ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    hlab_cas_tree_entry invalid_after_missing[] = {
        entry("a", HLAB_CAS_ENTRY_FILE, missing), entry("z/", HLAB_CAS_ENTRY_FILE, zero)
    };
    REF_ERROR(hlab_cas_put_tree(store, invalid_after_missing, COUNT(invalid_after_missing), ref_out, &error),
              HLAB_CAS_ERR_INVALID, NULL);
}

static void check_invalid_node_and_closure(hlab_cas_store *store) {
    hlab_cas_error *error = NULL;
    wire_ref zero, tree, node, missing, bad_kind, bad_algorithm, ref_out;
    make_ref(zero, 1, 1, zero_digest);
    make_ref(tree, 2, 10, empty_tree_digest);
    make_ref(node, 3, 58, node_digest);
    make_ref(missing, 3, 58, "0000000000000000000000000000000000000000000000000000000000000000");
    memcpy(bad_kind, node, sizeof(node));
    memcpy(bad_algorithm, node, sizeof(node));
    bad_kind[0] = 4;
    bad_algorithm[9] = 2;
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));
    hlab_cas_bytes *refs_out = refs_sentinel, *payload_out = payload_sentinel;

    REF_ERROR(hlab_cas_put_node(NULL, NULL, 0, NULL, 0, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    REF_ERROR(hlab_cas_put_node(store, NULL, 1, NULL, 0, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    REF_ERROR(hlab_cas_put_node(store, NULL, 0, NULL, 1, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    REF_ERROR(hlab_cas_put_node(store, bad_kind, 1, NULL, 0, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    REF_ERROR(hlab_cas_put_node(store, bad_algorithm, 1, NULL, 0, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    INVALID(hlab_cas_put_node(store, NULL, 0, NULL, 0, NULL, &error));
    assert(hlab_cas_put_node(store, NULL, 1, NULL, 0, ref_out, NULL) == HLAB_CAS_ERR_INVALID);
    assert(!memcmp(ref_out, ref_sentinel, sizeof(ref_out)));

    uint8_t *payload = calloc(65537, 1);
    assert(payload);
    REF_ERROR(hlab_cas_put_node(store, NULL, 0, payload, 65537, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    wire_ref refs[2];
    memcpy(refs[0], missing, sizeof(missing));
    memcpy(refs[1], bad_kind, sizeof(bad_kind));
    REF_ERROR(hlab_cas_put_node(store, refs[0], 2, NULL, 0, ref_out, &error), HLAB_CAS_ERR_INVALID, NULL);

    BYTES_ERROR(hlab_cas_read_node(NULL, node, &refs_out, &payload_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, NULL, &refs_out, &payload_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, zero, &refs_out, &payload_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, tree, &refs_out, &payload_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, bad_kind, &refs_out, &payload_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, bad_algorithm, &refs_out, &payload_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, missing, NULL, &payload_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, missing, &refs_out, NULL, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, node, &refs_out, &refs_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    assert(hlab_cas_read_node(store, zero, &refs_out, &payload_out, NULL) == HLAB_CAS_ERR_INVALID);
    assert(refs_out == refs_sentinel);
    assert(payload_out == payload_sentinel);

    BYTES_ERROR(hlab_cas_closure(NULL, node, &refs_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_closure(store, NULL, &refs_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_closure(store, bad_kind, &refs_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    BYTES_ERROR(hlab_cas_closure(store, bad_algorithm, &refs_out, &error), HLAB_CAS_ERR_INVALID, NULL);
    INVALID(hlab_cas_closure(store, missing, NULL, &error));
    assert(hlab_cas_closure(store, NULL, &refs_out, NULL) == HLAB_CAS_ERR_INVALID);
    assert(refs_out == refs_sentinel);

    assert(hlab_cas_put_node(store, NULL, 0, payload, 65536, ref_out, NULL) == HLAB_CAS_OK);
    assert(hlab_cas_read_node(store, ref_out, &refs_out, &payload_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, NULL, 0);
    check_bytes(payload_out, payload, 65536);
    free(payload);
    assert(hlab_cas_closure(store, ref_out, &refs_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, ref_out, sizeof(ref_out));
}

static void check_invalid_materialize(hlab_cas_store *store, const char *work) {
    hlab_cas_error *error = NULL;
    wire_ref zero, tree, node, missing, bad_kind, bad_algorithm;
    make_ref(zero, 1, 1, zero_digest);
    make_ref(tree, 2, 10, empty_tree_digest);
    make_ref(node, 3, 58, node_digest);
    make_ref(missing, 2, 10, "0000000000000000000000000000000000000000000000000000000000000000");
    memcpy(bad_kind, tree, sizeof(tree));
    memcpy(bad_algorithm, tree, sizeof(tree));
    bad_kind[0] = 4;
    bad_algorithm[9] = 2;
    char dest[4096], embedded_nul[4096];
    join(dest, sizeof(dest), work, "rejected-tree");
    join(embedded_nul, sizeof(embedded_nul), work, "rejected-tree?trailing");
    *strrchr(embedded_nul, '?') = 0;
    INVALID(hlab_cas_materialize_tree(NULL, tree, B(dest), 0, &error));
    INVALID(hlab_cas_materialize_tree(store, NULL, B(dest), 0, &error));
    INVALID(hlab_cas_materialize_tree(store, zero, B(dest), 0, &error));
    INVALID(hlab_cas_materialize_tree(store, node, B(dest), 0, &error));
    INVALID(hlab_cas_materialize_tree(store, bad_kind, B(dest), 0, &error));
    INVALID(hlab_cas_materialize_tree(store, bad_algorithm, B(dest), 0, &error));
    INVALID(hlab_cas_materialize_tree(store, tree, NULL, 1, 0, &error));
    INVALID(hlab_cas_materialize_tree(store, tree, NULL, 0, 0, &error));
    INVALID(hlab_cas_materialize_tree(store, missing, B("relative"), 0, &error));
    INVALID(hlab_cas_materialize_tree(store, tree, (const uint8_t *)embedded_nul,
                                     strlen(dest) + sizeof("?trailing") - 1, 0, &error));
    INVALID(hlab_cas_materialize_tree(store, tree, B(work), 2, &error));
    assert(hlab_cas_materialize_tree(store, tree, B(work), 2, NULL) == HLAB_CAS_ERR_INVALID);
    check_absent(dest);

    char existing[4096], child[4096];
    CASE(hlab_cas_materialize_tree(store, tree, B(work), 0, &error), HLAB_CAS_ERR_EXISTS, NULL);
    join(existing, sizeof(existing), work, "existing-file");
    write_file(existing, "old", 3);
    CASE(hlab_cas_materialize_tree(store, tree, B(existing), 0, &error), HLAB_CAS_ERR_EXISTS, NULL);
    check_file(existing, (const uint8_t *)"old", 3);
    join(existing, sizeof(existing), work, "existing-pipe");
    assert(!mkfifo(existing, 0600));
    CASE(hlab_cas_materialize_tree(store, tree, B(existing), 0, &error), HLAB_CAS_ERR_EXISTS, NULL);
    join(existing, sizeof(existing), work, "existing-dangling");
    assert(!symlink("does-not-exist", existing));
    CASE(hlab_cas_materialize_tree(store, tree, B(existing), 0, &error), HLAB_CAS_ERR_EXISTS, NULL);
    join(existing, sizeof(existing), work, "exists-ancestor");
    assert(!symlink(".", existing));
    join(child, sizeof(child), existing, "rejected-tree");
    CASE(hlab_cas_materialize_tree(store, tree, B(child), 0, &error), HLAB_CAS_ERR_IO, NULL);
    check_absent(dest);
    join(existing, sizeof(existing), work, "no-parent");
    join(child, sizeof(child), existing, "rejected-tree");
    CASE(hlab_cas_materialize_tree(store, tree, B(child), 0, &error), HLAB_CAS_ERR_IO, NULL);
    check_absent(existing);
}

static void check_bad_blob(hlab_cas_store *store, const char *work, const char *name,
                           int32_t code, const wire_ref root, const wire_ref sub,
                           const wire_ref bad, const wire_ref other) {
    hlab_cas_error *error = NULL;
    char dest[4096], path[4096], lib[4096], suffix[256];
    wire_ref ref_out, published, refs[2];
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));
    const hlab_cas_tree_entry entries[] = {
        entry("z", HLAB_CAS_ENTRY_FILE, other), entry("a", HLAB_CAS_ENTRY_FILE, bad)
    };
    memcpy(refs[0], bad, sizeof(refs[0]));
    memcpy(refs[1], other, sizeof(refs[1]));
    object_suffix(suffix, sizeof(suffix), code, bad, "");
    /* Both dependencies fail differently. The first one checked must be
     * "a" for the tree and refs[0] for the node. */
    REF_ERROR(hlab_cas_put_tree(store, entries, COUNT(entries), ref_out, &error), code, suffix);
    REF_ERROR(hlab_cas_put_node(store, refs[0], COUNT(refs), NULL, 0, ref_out, &error), code, suffix);

    /* A direct child is verified, but a child's children are not read by
     * publication. Closure skips blobs even when we know both are bad. */
    hlab_cas_tree_entry outer = entry("another", HLAB_CAS_ENTRY_DIRECTORY, root);
    assert(hlab_cas_put_tree(store, &outer, 1, published, NULL) == HLAB_CAS_OK);
    assert(hlab_cas_put_node(store, root, 1, NULL, 0, published, NULL) == HLAB_CAS_OK);
    wire_ref expected[4];
    memcpy(expected[0], root, sizeof(expected[0]));
    memcpy(expected[1], sub, sizeof(expected[1]));
    memcpy(expected[2], other, sizeof(expected[2]));
    memcpy(expected[3], bad, sizeof(expected[3]));
    hlab_cas_bytes *refs_out;
    assert(hlab_cas_closure(store, root, &refs_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, expected, sizeof(expected));

    join(dest, sizeof(dest), work, name);
    CASE(hlab_cas_materialize_blob(store, bad, B(dest), 0, &error), code, suffix);
    check_absent(dest);
    object_suffix(suffix, sizeof(suffix), code, bad, " at \"lib/a\\\"b\\\\\\x0a\\x1f ~\\x7f\\x80\\xff\"");
    CASE(hlab_cas_materialize_tree(store, root, B(dest), 1, &error), code, suffix);
    assert(!chmod(dest, 0700));
    join(path, sizeof(path), dest, "first");
    char target[8];
    assert(readlink(path, target, sizeof(target)) == 1);
    assert(target[0] == '.');
    join(lib, sizeof(lib), dest, "lib");
    assert(!chmod(lib, 0700));
    join(path, sizeof(path), lib, nested_name);
    check_absent(path);
    join(path, sizeof(path), dest, "z");
    check_absent(path);
}

static void check_read_tree_error(hlab_cas_store *store, const wire_ref ref, int32_t code,
                                  const char *label) {
    char suffix[128];
    const char *expected = NULL;
    if (code == HLAB_CAS_ERR_MISSING || code == HLAB_CAS_ERR_CORRUPT) {
        object_suffix(suffix, sizeof(suffix), code, ref, "");
        expected = suffix;
    }
    max_align_t marker;
    hlab_cas_tree *sentinel = (hlab_cas_tree *)(void *)&marker;
    hlab_cas_tree *out = sentinel;
    hlab_cas_error *error = NULL;
    int32_t status = hlab_cas_read_tree(store, ref, &out, &error);
    expect_case(status, code, &error, expected, label, __LINE__);
    assert(out == sentinel);
}

static void check_unreadable_objects(hlab_cas_store *store, const char *work, const char *store_path) {
    hlab_cas_error *error = NULL;
    wire_ref zero, other, sub, root, node, tree, ref_out;
    char source[4096], bad_blob[4096], other_blob[4096], branch[4096], leaf[4096], saved[4096], dest[4096], suffix[256];
    make_ref(zero, 1, 1, zero_digest);
    make_ref(other, 1, 0, "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262");
    make_ref(tree, 2, 10, empty_tree_digest);
    make_ref(node, 3, 58, node_digest);
    hlab_cas_bytes *refs_out = refs_sentinel, *payload_out = payload_sentinel;
    join(branch, sizeof(branch), store_path, "objects/tree/40");
    check_absent(branch);
    check_read_tree_error(store, tree, HLAB_CAS_ERR_MISSING, "missing tree shard");
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, tree, "");
    BYTES_ERROR(hlab_cas_closure(store, tree, &refs_out, &error), HLAB_CAS_ERR_MISSING, suffix);
    assert(!mkdir(branch, 0700));
    object_path(leaf, sizeof(leaf), store_path, tree);
    check_absent(leaf);
    check_read_tree_error(store, tree, HLAB_CAS_ERR_MISSING, "missing tree file in an existing shard");
    assert(!rmdir(branch));

    join(source, sizeof(source), work, "vector-zero");
    assert(hlab_cas_put_file(store, B(source), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, zero, sizeof(ref_out)));
    join(source, sizeof(source), work, "vector-empty");
    assert(hlab_cas_put_file(store, B(source), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, other, sizeof(ref_out)));
    hlab_cas_tree_entry bad_entry = entry(nested_name, HLAB_CAS_ENTRY_FILE, zero);
    assert(hlab_cas_put_tree(store, &bad_entry, 1, sub, NULL) == HLAB_CAS_OK);
    hlab_cas_tree_entry entries[] = {
        entry("z", HLAB_CAS_ENTRY_FILE, other),
        entry("lib", HLAB_CAS_ENTRY_DIRECTORY, sub),
        link_entry("first", "."),
    };
    assert(hlab_cas_put_tree(store, entries, COUNT(entries), root, NULL) == HLAB_CAS_OK);
    const uint8_t payload[] = {0xff, 0};
    assert(hlab_cas_put_node(store, zero, 1, payload, sizeof(payload), ref_out, NULL) == HLAB_CAS_OK);
    assert(!memcmp(ref_out, node, sizeof(ref_out)));

    object_path(bad_blob, sizeof(bad_blob), store_path, zero);
    object_path(other_blob, sizeof(other_blob), store_path, other);
    join(saved, sizeof(saved), work, "saved");
    assert(!rename(bad_blob, saved));
    corrupt_object(other_blob, '!');
    check_shallow_read(store, sub, &bad_entry, 1);
    check_bad_blob(store, work, "missing-nested", HLAB_CAS_ERR_MISSING, root, sub, zero, other);
    assert(hlab_cas_read_node(store, node, &refs_out, &payload_out, NULL) == HLAB_CAS_OK);
    check_bytes(refs_out, zero, sizeof(zero));
    check_bytes(payload_out, payload, sizeof(payload));
    wire_ref wrong_size;
    make_ref(wrong_size, 3, 59, node_digest);
    refs_out = refs_sentinel;
    payload_out = payload_sentinel;
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_CORRUPT, wrong_size, "");
    BYTES_ERROR(hlab_cas_read_node(store, wrong_size, &refs_out, &payload_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);

    assert(!rename(saved, bad_blob));
    assert(!unlink(other_blob));
    corrupt_object(bad_blob, '!');
    check_bad_blob(store, work, "corrupt-nested", HLAB_CAS_ERR_CORRUPT, root, sub, zero, other);

    /* A root that was never published, and roots or children that become
     * corrupt after publication. None may publish outputs. */
    hlab_cas_tree_entry directory = entry("lib", HLAB_CAS_ENTRY_DIRECTORY, tree);
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));
    refs_out = refs_sentinel;
    payload_out = payload_sentinel;
    join(dest, sizeof(dest), work, "missing-root");
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, tree, "");
    REF_ERROR(hlab_cas_put_tree(store, &directory, 1, ref_out, &error), HLAB_CAS_ERR_MISSING, suffix);
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, tree, " at \".\"");
    CASE(hlab_cas_materialize_tree(store, tree, B(dest), 1, &error), HLAB_CAS_ERR_MISSING, suffix);
    check_absent(dest);

    object_path(branch, sizeof(branch), store_path, sub);
    object_path(leaf, sizeof(leaf), store_path, node);
    assert(!rename(leaf, saved));
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, node, "");
    BYTES_ERROR(hlab_cas_read_node(store, node, &refs_out, &payload_out, &error), HLAB_CAS_ERR_MISSING, suffix);
    BYTES_ERROR(hlab_cas_closure(store, node, &refs_out, &error), HLAB_CAS_ERR_MISSING, suffix);
    assert(!rename(saved, leaf));
    corrupt_object(leaf, '!');
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_CORRUPT, node, "");
    BYTES_ERROR(hlab_cas_read_node(store, node, &refs_out, &payload_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);
    BYTES_ERROR(hlab_cas_closure(store, node, &refs_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);
    REF_ERROR(hlab_cas_put_node(store, node, 1, NULL, 0, ref_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);

    corrupt_object(branch, '!');
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_CORRUPT, sub, "");
    directory.ref = sub;
    REF_ERROR(hlab_cas_put_tree(store, &directory, 1, ref_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);
    BYTES_ERROR(hlab_cas_closure(store, root, &refs_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);
    join(dest, sizeof(dest), work, "corrupt-root");
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_CORRUPT, sub, " at \".\"");
    CASE(hlab_cas_materialize_tree(store, sub, B(dest), 1, &error), HLAB_CAS_ERR_CORRUPT, suffix);
    check_absent(dest);
    join(dest, sizeof(dest), work, "corrupt-directory");
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_CORRUPT, sub, " at \"lib\"");
    CASE(hlab_cas_materialize_tree(store, root, B(dest), 1, &error), HLAB_CAS_ERR_CORRUPT, suffix);
    assert(!chmod(dest, 0700));
    char lib[4096];
    join(lib, sizeof(lib), dest, "lib");
    check_absent(lib);
    assert(!unlink(branch));
    const hlab_cas_tree_entry sorted[] = {entries[2], entries[1], entries[0]};
    check_shallow_read(store, root, sorted, COUNT(sorted));
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, sub, "");
    BYTES_ERROR(hlab_cas_closure(store, root, &refs_out, &error), HLAB_CAS_ERR_MISSING, suffix);
    join(dest, sizeof(dest), work, "missing-directory");
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, sub, " at \"lib\"");
    CASE(hlab_cas_materialize_tree(store, root, B(dest), 1, &error), HLAB_CAS_ERR_MISSING, suffix);
    assert(!chmod(dest, 0700));
    join(lib, sizeof(lib), dest, "lib");
    check_absent(lib);
}

static void inject_object(const char *store_path, const wire_ref ref, const void *stored, size_t len) {
    char file[4096];
    object_path(file, sizeof(file), store_path, ref);
    char *slash = strrchr(file, '/');
    assert(slash);
    *slash = 0;
    if (mkdir(file, 0700)) assert(errno == EEXIST);
    *slash = '/';
    check_absent(file);
    write_file(file, stored, len);
}

static void check_bad_node_syntax_and_sizes(hlab_cas_store *store, const char *store_path) {
    hlab_cas_error *error = NULL;
    hlab_cas_bytes *refs_out = refs_sentinel, *payload_out = payload_sentinel;
    wire_ref malformed, conflict, zero, wrong_size;
    char suffix[128];
    /* A tree under a node reference has the right size and digest but the
     * wrong canonical syntax. The tree bytes are from docs/canonical.md. */
    const uint8_t wrong_kind[] = "HOBJ\0HCAS\x02\x01\x01\0\0\0\x02\xffx\x03\x03\0../";
    make_ref(malformed, 3, 19, link_digest);
    inject_object(store_path, malformed, wrong_kind, sizeof(wrong_kind) - 1);
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_CORRUPT, malformed, "");
    BYTES_ERROR(hlab_cas_read_node(store, malformed, &refs_out, &payload_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);
    BYTES_ERROR(hlab_cas_closure(store, malformed, &refs_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);

    /* Bypass present-before-referenced: the stored node is canonical, but
     * lists two different sizes for the same blob digest. Its digest was
     * computed independently with Zig's BLAKE3. */
    uint8_t stored[103] = "HOBJ\0HCAS\x03\x01\x02\0\0\0";
    make_ref(zero, 1, 1, zero_digest);
    make_ref(wrong_size, 1, 2, zero_digest);
    memcpy(stored + 15, zero, sizeof(zero));
    memcpy(stored + 15 + sizeof(zero), wrong_size, sizeof(wrong_size));
    make_ref(conflict, 3, 98, "e375461dc641c86cd5d01d3f21b210830e241680c7c75e96f56421d739068f74");
    inject_object(store_path, conflict, stored, sizeof(stored));
    int n = snprintf(suffix, sizeof(suffix), "conflicting sizes for b3:%s", zero_digest);
    assert(n > 0 && (size_t)n < sizeof(suffix));
    BYTES_ERROR(hlab_cas_closure(store, conflict, &refs_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);

    /* Different kinds can share a digest, but must agree on size. Both
     * children are encountered while visiting this node, without opening
     * the blob or tree. The node digest is from Zig's BLAKE3. */
    wire_ref tree, wrong_blob_size, cross_kind;
    make_ref(tree, 2, 10, empty_tree_digest);
    make_ref(wrong_blob_size, 1, 11, empty_tree_digest);
    memcpy(stored + 15, wrong_blob_size, sizeof(wrong_blob_size));
    memcpy(stored + 15 + sizeof(wrong_blob_size), tree, sizeof(tree));
    make_ref(cross_kind, 3, 98, "acc99f07c3642a3f319771a5f2f7f759f143572123a2bb5059937884786072dd");
    inject_object(store_path, cross_kind, stored, sizeof(stored));
    n = snprintf(suffix, sizeof(suffix), "conflicting sizes for b3:%s", empty_tree_digest);
    assert(n > 0 && (size_t)n < sizeof(suffix));
    BYTES_ERROR(hlab_cas_closure(store, cross_kind, &refs_out, &error), HLAB_CAS_ERR_CORRUPT, suffix);

    /* The namespace is missing, rather than only a shard/object. */
    char namespace[4096], saved[4096], dest[4096];
    wire_ref ref_out;
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));
    join(namespace, sizeof(namespace), store_path, "objects/node");
    join(saved, sizeof(saved), store_path, "saved-node-namespace");
    assert(!rename(namespace, saved));
    REF_ERROR(hlab_cas_put_node(store, conflict, 1, NULL, 0, ref_out, &error), HLAB_CAS_ERR_IO, NULL);
    BYTES_ERROR(hlab_cas_read_node(store, conflict, &refs_out, &payload_out, &error), HLAB_CAS_ERR_IO, NULL);
    BYTES_ERROR(hlab_cas_closure(store, conflict, &refs_out, &error), HLAB_CAS_ERR_IO, NULL);
    assert(!rename(saved, namespace));
    join(namespace, sizeof(namespace), store_path, "objects/tree");
    join(saved, sizeof(saved), store_path, "saved-tree-namespace");
    assert(!rename(namespace, saved));
    check_read_tree_error(store, tree, HLAB_CAS_ERR_IO, "missing tree namespace");
    hlab_cas_tree_entry directory = entry("directory", HLAB_CAS_ENTRY_DIRECTORY, tree);
    REF_ERROR(hlab_cas_put_tree(store, &directory, 1, ref_out, &error), HLAB_CAS_ERR_IO, NULL);
    join(dest, sizeof(dest), store_path, "io-error-tree");
    CASE(hlab_cas_materialize_tree(store, tree, B(dest), 0, &error), HLAB_CAS_ERR_IO, NULL);
    check_absent(dest);
    assert(!rename(saved, namespace));
}

static void check_bad_tree_syntax_and_sizes(hlab_cas_store *store, const char *store_path) {
    wire_ref link;
    hlab_cas_tree_entry symlink = link_entry("\xffx", "../");
    assert(hlab_cas_put_tree(store, &symlink, 1, link, NULL) == HLAB_CAS_OK);
    wire_ref expected;
    make_ref(expected, 2, 19, link_digest);
    assert(!memcmp(link, expected, sizeof(link)));
    char path[4096];
    object_path(path, sizeof(path), store_path, link);
    /* Change only the last byte of the target: the result still decodes as a tree. */
    FILE *file = fopen(path, "r+b");
    assert(file && !fseek(file, -1, SEEK_END) && fputc('!', file) == '!' && !fclose(file));
    check_read_tree_error(store, link, HLAB_CAS_ERR_CORRUPT, "tree with a changed byte");
    /* Removing that byte leaves the original bytes, shortened by one. */
    assert(!truncate(path, 5 + sizeof(symlink_tree_canonical) - 2));
    check_read_tree_error(store, link, HLAB_CAS_ERR_CORRUPT, "shortened tree file");

    /* Each stored byte sequence has its true size and digest in the tree
     * reference. It can only be rejected when interpreted as a canonical tree. */
    const uint8_t node[] = "HCAS\x03\x01\0\0\0\0\0\0\0\0";
    const uint8_t unsorted[] = "HCAS\x02\x01\x02\0\0\0"
        "\x01" "b" "\x03\x01\0x" "\x01" "a" "\x03\x01\0x";
    const uint8_t duplicate[] = "HCAS\x02\x01\x02\0\0\0"
        "\x01" "a" "\x03\x01\0x" "\x01" "a" "\x03\x01\0x";
    const uint8_t unknown_type[] = "HCAS\x02\x01\x01\0\0\0\x01" "a" "\x04\x01\0x";
    const uint8_t dot_name[] = "HCAS\x02\x01\x01\0\0\0\x01.\x03\x01\0x";
    uint8_t directory_with_blob[13 + HLAB_CAS_REF_SIZE] = "HCAS\x02\x01\x01\0\0\0\x01" "d" "\x02";
    make_ref(directory_with_blob + 13, 1, 1, zero_digest);
    const uint8_t count_too_high[] = "HCAS\x02\x01\x02\0\0\0\x01" "a" "\x03\x01\0x";
    const uint8_t trailing_byte[] = "HCAS\x02\x01\x01\0\0\0\x01" "a" "\x03\x01\0x!";
    const struct {
        const char *label;
        const uint8_t *bytes;
        size_t len;
    } cases[] = {
        {"canonical node under a tree reference", node, sizeof(node) - 1},
        {"unsorted names", unsorted, sizeof(unsorted) - 1},
        {"duplicate name", duplicate, sizeof(duplicate) - 1},
        {"unknown entry type", unknown_type, sizeof(unknown_type) - 1},
        {"dot name", dot_name, sizeof(dot_name) - 1},
        {"directory referencing a blob", directory_with_blob, sizeof(directory_with_blob)},
        {"tree count above the number of entries", count_too_high, sizeof(count_too_high) - 1},
        {"trailing byte", trailing_byte, sizeof(trailing_byte) - 1},
    };
    const uint8_t storage_header[] = "HOBJ\0";
    for (size_t i = 0; i < COUNT(cases); ++i) {
        uint8_t digest[HLAB_CAS_DIGEST_SIZE], stored[sizeof(storage_header) - 1 + sizeof(directory_with_blob)];
        wire_ref ref;
        char hex[65];
        size_t header_len = sizeof(storage_header) - 1;
        assert(cases[i].len <= sizeof(stored) - header_len);
        assert(hlab_cas_blake3(cases[i].bytes, cases[i].len, digest, NULL) == HLAB_CAS_OK);
        digest_hex(hex, digest);
        make_ref(ref, 2, cases[i].len, hex);
        memcpy(stored, storage_header, header_len);
        memcpy(stored + header_len, cases[i].bytes, cases[i].len);
        inject_object(store_path, ref, stored, header_len + cases[i].len);
        check_read_tree_error(store, ref, HLAB_CAS_ERR_CORRUPT, cases[i].label);
    }
}

static void check_unpublished(hlab_cas_store *store, const char *store_path, const wire_ref ref) {
    uint8_t present = 23;
    assert(hlab_cas_contains(store, ref, &present, NULL) == HLAB_CAS_OK);
    char path[4096];
    object_path(path, sizeof(path), store_path, ref);
    struct stat st;
    int status = lstat(path, &st);
    if (present != 0 || status == 0) fprintf(stderr, "rejected publication left %s\n", path);
    assert(present == 0);
    assert(status == -1);
    assert(errno == ENOENT);
}

static void check_long_tree_message(hlab_cas_store *store, const char *store_path, const char *work) {
    enum { depth = 8, name_len = 255 };
    char name[name_len + 1], at[sizeof(" at \"\"") + depth * name_len * 4 + depth - 1];
    memset(name, 0xff, name_len);
    name[name_len] = 0;
    wire_ref leaf, root, parent;
    make_ref(leaf, 2, 10, empty_tree_digest);
    assert(hlab_cas_put_tree(store, NULL, 0, root, NULL) == HLAB_CAS_OK);
    assert(!memcmp(root, leaf, sizeof(root)));

    char *end = at + sizeof(" at \"") - 1;
    memcpy(at, " at \"", sizeof(" at \"") - 1);
    for (size_t i = 0; i < depth; ++i) {
        hlab_cas_tree_entry directory = entry(name, HLAB_CAS_ENTRY_DIRECTORY, root);
        assert(hlab_cas_put_tree(store, &directory, 1, parent, NULL) == HLAB_CAS_OK);
        memcpy(root, parent, sizeof(root));
        if (i) *end++ = '/';
        for (size_t j = 0; j < name_len; ++j) {
            memcpy(end, "\\xff", 4);
            end += 4;
        }
    }
    memcpy(end, "\"", 2);

    hlab_cas_error *error = NULL;
    char leaf_path[4096], dest[4096], suffix[sizeof(at) + 128];
    object_path(leaf_path, sizeof(leaf_path), store_path, leaf);
    assert(!unlink(leaf_path));
    join(dest, sizeof(dest), work, "long-missing-tree");
    object_suffix(suffix, sizeof(suffix), HLAB_CAS_ERR_MISSING, leaf, at);
    assert(strlen(suffix) > 8192);
    CASE(hlab_cas_materialize_tree(store, root, B(dest), 1, &error), HLAB_CAS_ERR_MISSING, suffix);
}

static void check_rejected_child(hlab_cas_store *healthy, hlab_cas_store *faulty, const char *store_path,
                                 const char *work, const wire_ref child, const hlab_cas_tree_entry *edge) {
    hlab_cas_error *error = NULL;
    char path[4096], saved[4096], suffix[128];
    wire_ref rejected_tree, rejected_node, ref_out;
    if (edge) assert(hlab_cas_put_tree(healthy, edge, 1, rejected_tree, NULL) == HLAB_CAS_OK);
    assert(hlab_cas_put_node(healthy, child, 1, B("rejected child"), rejected_node, NULL) == HLAB_CAS_OK);
    object_path(path, sizeof(path), store_path, child);
    join(saved, sizeof(saved), work, "saved-child");
    assert(!rename(path, saved));
    memcpy(ref_out, ref_sentinel, sizeof(ref_out));

    const int32_t codes[] = {HLAB_CAS_ERR_MISSING, HLAB_CAS_ERR_CORRUPT};
    for (size_t i = 0; i < COUNT(codes); ++i) {
        int32_t code = codes[i];
        object_suffix(suffix, sizeof(suffix), code, child, "");
        if (edge) {
            int32_t status = hlab_cas_put_tree(faulty, edge, 1, ref_out, &error);
            expect_case(status, code, &error, suffix, (const char *)edge->name, __LINE__);
            assert(!memcmp(ref_out, ref_sentinel, sizeof(ref_out)));
            check_unpublished(faulty, store_path, rejected_tree);
        }
        int32_t status = hlab_cas_put_node(faulty, child, 1, B("rejected child"), ref_out, &error);
        expect_case(status, code, &error, suffix, kind_name[child[0]], __LINE__);
        assert(!memcmp(ref_out, ref_sentinel, sizeof(ref_out)));
        check_unpublished(faulty, store_path, rejected_node);
        if (code == HLAB_CAS_ERR_MISSING) {
            assert(!rename(saved, path));
            corrupt_object(path, '!');
        }
    }
}

static void check_rejected_publications(hlab_cas_store *healthy, hlab_cas_store *faulty,
                                        const char *store_path, const char *work) {
    char source[4096];
    wire_ref child, blob;
    join(source, sizeof(source), work, "vector-zero");
    const char *names[] = {"regular", "executable", "directory"};
    for (uint8_t type = HLAB_CAS_ENTRY_FILE; type <= HLAB_CAS_ENTRY_DIRECTORY; ++type) {
        if (type == HLAB_CAS_ENTRY_DIRECTORY) {
            assert(hlab_cas_put_tree(faulty, NULL, 0, child, NULL) == HLAB_CAS_OK);
        } else {
            assert(hlab_cas_put_file(faulty, B(source), child, NULL) == HLAB_CAS_OK);
        }
        hlab_cas_tree_entry edge = entry(names[type], type, child);
        check_rejected_child(healthy, faulty, store_path, work, child, &edge);
    }

    /* A node has one more direct reference type than a tree entry. Repair
     * the fixture's blob, then publish the same canonical ff00 node that
     * is already present in the healthy instance. */
    const uint8_t payload[] = {0xff, 0};
    assert(hlab_cas_put_file(faulty, B(source), blob, NULL) == HLAB_CAS_OK);
    assert(hlab_cas_put_node(faulty, blob, 1, payload, sizeof(payload), child, NULL) == HLAB_CAS_OK);
    check_rejected_child(healthy, faulty, store_path, work, child, NULL);
}

static void check_existing_dest_precedence(hlab_cas_store *store, const char *store_path, const char *work) {
    char paths[3][4096], kept[4096], source[4096], object[4096], saved[4096];
    join(paths[0], sizeof(paths[0]), work, "keep-file");
    join(paths[1], sizeof(paths[1]), work, "keep-directory");
    join(paths[2], sizeof(paths[2]), work, "keep-dangling-symlink");
    join(kept, sizeof(kept), paths[1], "keep-child");
    join(source, sizeof(source), work, "vector-zero");
    join(saved, sizeof(saved), work, "precedence-saved");
    write_file(paths[0], "file", 4);
    assert(!mkdir(paths[1], 0700));
    write_file(kept, "child", 5);
    const char target[] = "dangling-target";
    assert(!symlink(target, paths[2]));

    hlab_cas_error *error = NULL;
    wire_ref roots[2];
    assert(hlab_cas_put_file(store, B(source), roots[0], NULL) == HLAB_CAS_OK);
    assert(hlab_cas_put_tree(store, NULL, 0, roots[1], NULL) == HLAB_CAS_OK);
    const char *causes[] = {"absent root", "corrupt root"};
    for (size_t kind = 0; kind < COUNT(roots); ++kind) {
        object_path(object, sizeof(object), store_path, roots[kind]);
        assert(!rename(object, saved));
        for (size_t cause = 0; cause < COUNT(causes); ++cause) {
            for (size_t i = 0; i < COUNT(paths); ++i) {
                struct stat before, after;
                assert(!lstat(paths[i], &before));
                int32_t status = kind == 0
                    ? hlab_cas_materialize_blob(store, roots[kind], B(paths[i]), 0, &error)
                    : hlab_cas_materialize_tree(store, roots[kind], B(paths[i]), 1, &error);
                expect_case(status, HLAB_CAS_ERR_EXISTS, &error, NULL, causes[cause], __LINE__);
                assert(!lstat(paths[i], &after));
                assert(before.st_dev == after.st_dev && before.st_ino == after.st_ino);
                assert(before.st_mode == after.st_mode);
                check_file(paths[0], (const uint8_t *)"file", 4);
                check_file(kept, (const uint8_t *)"child", 5);
                char actual[sizeof(target)];
                assert(readlink(paths[2], actual, sizeof(actual)) == (ssize_t)(sizeof(target) - 1));
                assert(!memcmp(actual, target, sizeof(target) - 1));
            }
            if (cause == 0) {
                assert(!rename(saved, object));
                corrupt_object(object, '!');
            }
        }
    }
    join(saved, sizeof(saved), work, target);
    check_absent(saved);
}

int main(void) {
    umask(077);
    assert(HLAB_CAS_ABI_VERSION == 5 && hlab_cas_abi_version() == 5);
    check_buffer_hash();
    char cwd[4096], store_path[4096], work[4096];
    assert(getcwd(cwd, sizeof(cwd)));
    join(store_path, sizeof(store_path), cwd, "c-store");
    join(work, sizeof(work), cwd, "c-work");
    assert(!mkdir(work, 0700));
    char source[4096], dest[4096], rejected[4096], link[4096], via_link[4096], object[4096];
    join(source, sizeof(source), work, "input");
    join(dest, sizeof(dest), work, "restored");
    join(rejected, sizeof(rejected), work, "rejected");
    join(link, sizeof(link), work, "link");
    const uint8_t contents[] = {0, 0xff, '\n', 'K', 'u', 'r', 'a'};
    FILE *f = fopen(source, "wb");
    assert(f && fwrite(contents, 1, sizeof(contents), f) == sizeof(contents) && !fclose(f));

    hlab_cas_store *store = NULL;
    hlab_cas_error *error = NULL;
    expect(hlab_cas_store_open(B("relative"), &store, &error), HLAB_CAS_ERR_INVALID, &error, NULL);
    assert(!store);
    expect(hlab_cas_store_open(B(rejected), &store, &error), HLAB_CAS_ERR_IO, &error, NULL);
    assert(!store && access(rejected, F_OK) == -1);
    expect(hlab_cas_store_create(B("relative"), 1, B("b3"), B("none"), &error),
           HLAB_CAS_ERR_INVALID, &error, "invalid argument");
    expect(hlab_cas_store_create(B(store_path), 2, B("b3"), B("none"), &error),
           HLAB_CAS_ERR_INVALID, &error, "unsupported store configuration");
    expect(hlab_cas_store_create(B(store_path), 1, B("sha256"), B("none"), &error),
           HLAB_CAS_ERR_INVALID, &error, "unsupported store configuration");
    expect(hlab_cas_store_create(B(store_path), 1, B("b3"), B("gzip"), &error),
           HLAB_CAS_ERR_INVALID, &error, "unsupported store configuration");
    expect(hlab_cas_store_create(B(store_path), 1, NULL, 0, B("none"), &error),
           HLAB_CAS_ERR_INVALID, &error, "unsupported store configuration");
    assert(access(store_path, F_OK) == -1);
    assert(hlab_cas_store_create(B(store_path), 1, B("b3"), B("none"), &error) == HLAB_CAS_OK && !error);
    expect(hlab_cas_store_create(B(store_path), 1, B("b3"), B("none"), &error),
           HLAB_CAS_ERR_EXISTS, &error, "create store");
    expect(hlab_cas_store_create(B(source), 1, B("b3"), B("none"), &error),
           HLAB_CAS_ERR_EXISTS, &error, "create store");
    assert(hlab_cas_store_open(B(store_path), &store, &error) == HLAB_CAS_OK && store && !error);

    uint8_t ref[HLAB_CAS_REF_SIZE], published[HLAB_CAS_REF_SIZE], digest[HLAB_CAS_DIGEST_SIZE];
    assert(hlab_cas_hash_file(B(source), ref, &error) == HLAB_CAS_OK);
    assert(ref[0] == 1 && ref[1] == sizeof(contents) && ref[9] == 1);
    for (unsigned i = 2; i < 9; ++i) assert(!ref[i]);
    assert(hlab_cas_blake3(contents, sizeof(contents), digest, &error) == HLAB_CAS_OK && !error);
    assert(!memcmp(ref + 10, digest, sizeof(digest)));
    assert(!symlink("input", link));
    expect(hlab_cas_hash_file(B(link), published, &error), HLAB_CAS_ERR_IO, &error, NULL);
    expect(hlab_cas_put_file(store, B(link), published, &error), HLAB_CAS_ERR_IO, &error, NULL);
    assert(!unlink(link) && !symlink(".", link));
    join(via_link, sizeof(via_link), link, "input");
    expect(hlab_cas_hash_file(B(via_link), published, &error), HLAB_CAS_ERR_IO, &error, NULL);
    expect(hlab_cas_put_file(store, B(via_link), published, &error), HLAB_CAS_ERR_IO, &error, NULL);
    expect(hlab_cas_hash_file(B(work), published, &error), HLAB_CAS_ERR_IO, &error, NULL);
    expect(hlab_cas_put_file(store, B(work), published, &error), HLAB_CAS_ERR_IO, &error, NULL);

    uint8_t present = 23;
    assert(hlab_cas_contains(store, ref, &present, &error) == HLAB_CAS_OK && present == 0);
    assert(hlab_cas_put_file(store, B(source), published, &error) == HLAB_CAS_OK);
    assert(!memcmp(ref, published, sizeof(ref)));
    assert(hlab_cas_contains(store, ref, &present, &error) == HLAB_CAS_OK && present == 1);

    published[9] = 255;
    present = 23;
    expect(hlab_cas_contains(store, published, &present, &error), HLAB_CAS_ERR_INVALID, &error, NULL);
    assert(present == 23);
    expect(hlab_cas_materialize_blob(store, ref, B(dest), 2, &error), HLAB_CAS_ERR_INVALID, &error, NULL);
    assert(hlab_cas_materialize_blob(store, ref, B(dest), 1, &error) == HLAB_CAS_OK);
    check_file(dest, contents, sizeof(contents));
    struct stat mode;
    assert(!stat(dest, &mode) && (mode.st_mode & 0777) == 0755);
    int32_t status = hlab_cas_materialize_blob(store, ref, B(dest), 0, &error);
    assert(status == HLAB_CAS_ERR_EXISTS && error);
    hlab_cas_error *retained = error;
    assert(hlab_cas_contains(store, ref, &present, &error) == HLAB_CAS_OK && error == retained);
    expect(status, HLAB_CAS_ERR_EXISTS, &error, NULL);
    check_file(dest, contents, sizeof(contents));

    char hex[HLAB_CAS_DIGEST_SIZE * 2 + 1];
    digest_hex(hex, digest);
    int n = snprintf(object, sizeof(object), "%s/objects/blob/%.2s/b3:%s", store_path, hex, hex);
    assert(n > 0 && (size_t)n < sizeof(object));
    f = fopen(object, "r+b");
    assert(f && !fseek(f, -1, SEEK_END) && fputc('!', f) == '!' && !fclose(f));
    present = 23;
    expect(hlab_cas_contains(store, ref, &present, &error), HLAB_CAS_ERR_CORRUPT, &error, hex);
    assert(present == 23);
    expect(hlab_cas_materialize_blob(store, ref, B(rejected), 0, &error), HLAB_CAS_ERR_CORRUPT, &error, hex);
    assert(access(rejected, F_OK) == -1);
    assert(hlab_cas_put_file(store, B(source), published, &error) == HLAB_CAS_OK);
    assert(!memcmp(ref, published, sizeof(ref)));
    assert(hlab_cas_materialize_blob(store, ref, B(rejected), 0, &error) == HLAB_CAS_OK);
    check_file(rejected, contents, sizeof(contents));
    assert(!stat(rejected, &mode) && (mode.st_mode & 0777) == 0644);

    hlab_cas_store_close(store);
    store = NULL;
    join(object, sizeof(object), store_path, "objects/node");
    assert(!rmdir(object));
    expect(hlab_cas_store_open(B(store_path), &store, &error), HLAB_CAS_ERR_IO, &error, "objects/node");
    assert(!store && !mkdir(object, 0700));
    assert(hlab_cas_store_open(B(store_path), &store, NULL) == HLAB_CAS_OK);
    check_abi_success(store, work);
    check_invalid_tree(store);
    check_invalid_node_and_closure(store);
    check_invalid_materialize(store, work);
    check_oversized_arguments(store);
    hlab_cas_store *healthy = store;
    join(store_path, sizeof(store_path), cwd, "c-fault-store");
    assert(hlab_cas_store_create(B(store_path), 1, B("b3"), B("none"), NULL) == HLAB_CAS_OK);
    assert(hlab_cas_store_open(B(store_path), &store, NULL) == HLAB_CAS_OK);
    check_unreadable_objects(store, work, store_path);
    check_bad_node_syntax_and_sizes(store, store_path);
    check_long_tree_message(store, store_path, work);
    check_rejected_publications(healthy, store, store_path, work);
    check_existing_dest_precedence(store, store_path, work);
    check_bad_tree_syntax_and_sizes(store, store_path);
    check_tree_limit(healthy);
    check_node_limit(healthy);
    wire_ref link_tree;
    make_ref(link_tree, 2, 19, link_digest);
    hlab_cas_tree *read = NULL;
    assert(hlab_cas_read_tree(healthy, link_tree, &read, NULL) == HLAB_CAS_OK && read);
    const hlab_cas_tree_entry *entries = tree_entries(read, 1);
    hlab_cas_store_close(healthy);
    hlab_cas_tree_entry expected_link = link_entry("\xffx", "../");
    assert(tree_entries(read, 1) == entries);
    check_tree_entry(&entries[0], &expected_link);
    hlab_cas_tree_free(read);
    hlab_cas_store_close(store);
    hlab_cas_store_close(NULL);
    hlab_cas_error_free(NULL);
    puts("PASS static store C ABI: explicit creation, open, rejected configuration and existing paths");
    puts("PASS static store C ABI: buffer hash vectors and errors, ownership, verified output, existing destination, corruption and missing namespace");
    puts("PASS static store C ABI: tree and node vectors, ordered closures, materialization, diagnostics and byte buffers");
    puts("PASS static store C ABI 5: verified tree reads, canonical entries, errors, limits and ownership");
    return 0;
}
