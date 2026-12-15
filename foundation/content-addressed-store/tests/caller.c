#define _POSIX_C_SOURCE 200809L
#undef NDEBUG
#include "hlab-cas.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define B(s) (const uint8_t *)(s), strlen(s)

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
    assert(!strcmp(hex, "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213"));
}

int main(void) {
    assert(hlab_cas_abi_version() == HLAB_CAS_ABI_VERSION);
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
    hlab_cas_store_close(NULL);
    hlab_cas_error_free(NULL);
    puts("PASS static store C ABI: explicit creation, open, rejected configuration and existing paths");
    puts("PASS static store C ABI: buffer hash vectors and errors, ownership, verified output, existing destination, corruption and missing namespace");
    return 0;
}
