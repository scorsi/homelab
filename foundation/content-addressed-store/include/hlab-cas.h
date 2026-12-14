/*
 * Content-addressed store C ABI, version 3. Version 3 adds explicit instance creation.
 *
 * This hand-maintained header is the contract between the store and its non-Rust consumers. Every
 * buffer is a pointer and a length in bytes; paths are absolute and contain no NUL. A reference
 * is the 42-byte layout of docs/canonical.md: kind:u8 | size:u64 LE | algorithm:u8 | digest:32.
 *
 * Every fallible function returns HLAB_CAS_OK or an error code. On error, if `out_error` is not
 * NULL, *out_error receives an error object that the caller releases with hlab_cas_error_free; on
 * success *out_error is left unchanged. Objects allocated by the store are released only by the
 * matching hlab_cas_*_free or hlab_cas_store_close. A store handle is used by one thread at a time.
 */
#ifndef HLAB_CAS_H
#define HLAB_CAS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define HLAB_CAS_ABI_VERSION 3u
#define HLAB_CAS_REF_SIZE 42u
#define HLAB_CAS_DIGEST_SIZE 32u

enum {
    HLAB_CAS_OK = 0,
    HLAB_CAS_ERR_INVALID = 1, /* malformed argument, path or reference, or unsupported creation configuration */
    HLAB_CAS_ERR_IO = 2,      /* filesystem failure, incomplete or unsupported instance, unsupported file type */
    HLAB_CAS_ERR_CORRUPT = 3, /* detected corruption; the message names the object */
    HLAB_CAS_ERR_EXISTS = 4,  /* a destination that must be new already exists */
    HLAB_CAS_ERR_MEMORY = 5   /* allocation failure */
};

typedef struct hlab_cas_store hlab_cas_store;
typedef struct hlab_cas_error hlab_cas_error;

uint32_t hlab_cas_abi_version(void);

/* Error objects. The message stays valid until hlab_cas_error_free. */
int32_t hlab_cas_error_code(const hlab_cas_error *error);
void hlab_cas_error_message(const hlab_cas_error *error, const uint8_t **message, size_t *message_len);
void hlab_cas_error_free(hlab_cas_error *error);

/* BLAKE3-256 of a buffer. NULL data with nonzero length or NULL out_digest is invalid.
 * On success writes the complete digest; on error leaves out_digest unchanged. */
int32_t hlab_cas_blake3(const uint8_t *data, size_t data_len,
                      uint8_t out_digest[HLAB_CAS_DIGEST_SIZE], hlab_cas_error **out_error);

/* Blob reference of a regular file's bytes, without a store. Symbolic links are not followed. */
int32_t hlab_cas_hash_file(const uint8_t *path, size_t path_len,
                       uint8_t out_ref[HLAB_CAS_REF_SIZE], hlab_cas_error **out_error);

/* Create a new instance without opening a handle. The parent must exist and all configuration
 * values are required. The supported values are layout_version=1, algorithm="b3", encoding="none".
 * Unsupported configuration is HLAB_CAS_ERR_INVALID; an existing path is HLAB_CAS_ERR_EXISTS.
 * A filesystem failure after creating the directory may leave an incomplete instance. */
int32_t hlab_cas_store_create(const uint8_t *path, size_t path_len, uint32_t layout_version,
                            const uint8_t *algorithm, size_t algorithm_len,
                            const uint8_t *encoding, size_t encoding_len, hlab_cas_error **out_error);

/* Open an existing supported instance. This never creates, repairs or upgrades an instance. */
int32_t hlab_cas_store_open(const uint8_t *path, size_t path_len,
                        hlab_cas_store **out_store, hlab_cas_error **out_error);
void hlab_cas_store_close(hlab_cas_store *store);

/* Publish a regular file's bytes as a blob and return its reference. */
int32_t hlab_cas_put_file(hlab_cas_store *store, const uint8_t *path, size_t path_len,
                      uint8_t out_ref[HLAB_CAS_REF_SIZE], hlab_cas_error **out_error);

/* On success, *out_present is 1 if the object is stored and verified, 0 if it is absent.
 * A missing object namespace is HLAB_CAS_ERR_IO; a corrupt object is HLAB_CAS_ERR_CORRUPT. */
int32_t hlab_cas_contains(hlab_cas_store *store, const uint8_t ref[HLAB_CAS_REF_SIZE],
                      uint8_t *out_present, hlab_cas_error **out_error);

/* Write a verified blob to `dest`, which must not exist; `executable` is 0 or 1. */
int32_t hlab_cas_materialize_blob(hlab_cas_store *store, const uint8_t ref[HLAB_CAS_REF_SIZE],
                              const uint8_t *dest, size_t dest_len, uint8_t executable,
                              hlab_cas_error **out_error);

#ifdef __cplusplus
}
#endif

#endif
