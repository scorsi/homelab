/* Only the test executable wraps the ABI, counting objects owned by the caller. */
#undef NDEBUG
#include <assert.h>
#include <caml/mlvalues.h>
#include "hlab-cas.h"

static int stores;
static hlab_cas_error *owned_error;
static int fail_next_blake3;
static int incompatible_abi;

uint32_t __real_hlab_cas_abi_version(void);
int32_t __real_hlab_cas_store_create(const uint8_t *, size_t, uint32_t, const uint8_t *, size_t,
                                   const uint8_t *, size_t, hlab_cas_error **);
int32_t __real_hlab_cas_store_open(const uint8_t *, size_t, hlab_cas_store **, hlab_cas_error **);
void __real_hlab_cas_store_close(hlab_cas_store *);
void __real_hlab_cas_error_free(hlab_cas_error *);
int32_t __real_hlab_cas_blake3(const uint8_t *, size_t, uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_hash_file(const uint8_t *, size_t, uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_put_file(hlab_cas_store *, const uint8_t *, size_t, uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_contains(hlab_cas_store *, const uint8_t *, uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_materialize_blob(hlab_cas_store *, const uint8_t *, const uint8_t *, size_t,
                                     uint8_t, hlab_cas_error **);

static int32_t record(int32_t status, hlab_cas_error **error) {
    assert(!owned_error && error);
    if (status != HLAB_CAS_OK) {
        assert(*error);
        owned_error = *error;
    } else {
        assert(!*error);
    }
    return status;
}

uint32_t __wrap_hlab_cas_abi_version(void) {
    return incompatible_abi ? 0 : __real_hlab_cas_abi_version();
}

int32_t __wrap_hlab_cas_store_create(const uint8_t *path, size_t size, uint32_t version,
                                   const uint8_t *algorithm, size_t algorithm_len,
                                   const uint8_t *encoding, size_t encoding_len, hlab_cas_error **error) {
    assert(!incompatible_abi);
    return record(__real_hlab_cas_store_create(path, size, version, algorithm, algorithm_len,
                                              encoding, encoding_len, error), error);
}

int32_t __wrap_hlab_cas_store_open(const uint8_t *path, size_t size, hlab_cas_store **store, hlab_cas_error **error) {
    assert(!incompatible_abi);
    int32_t status = record(__real_hlab_cas_store_open(path, size, store, error), error);
    if (status == HLAB_CAS_OK) {
        assert(*store && stores == 0);
        ++stores;
    }
    return status;
}

void __wrap_hlab_cas_store_close(hlab_cas_store *store) {
    assert(store && stores == 1 && !owned_error);
    --stores;
    __real_hlab_cas_store_close(store);
}

void __wrap_hlab_cas_error_free(hlab_cas_error *error) {
    assert(error && error == owned_error);
    owned_error = NULL;
    __real_hlab_cas_error_free(error);
}

int32_t __wrap_hlab_cas_blake3(const uint8_t *data, size_t size, uint8_t *digest, hlab_cas_error **error) {
    assert(!incompatible_abi);
    if (fail_next_blake3) {
        fail_next_blake3 = 0;
        /* Get a real owned error from a rejected ABI call without writing to digest. */
        uint8_t ref[HLAB_CAS_REF_SIZE];
        int32_t status = __real_hlab_cas_hash_file(NULL, 0, ref, error);
        assert(status == HLAB_CAS_ERR_INVALID);
        return record(status, error);
    }
    return record(__real_hlab_cas_blake3(data, size, digest, error), error);
}

int32_t __wrap_hlab_cas_hash_file(const uint8_t *path, size_t size, uint8_t *ref, hlab_cas_error **error) {
    assert(!incompatible_abi);
    return record(__real_hlab_cas_hash_file(path, size, ref, error), error);
}

int32_t __wrap_hlab_cas_put_file(hlab_cas_store *store, const uint8_t *path, size_t size,
                             uint8_t *ref, hlab_cas_error **error) {
    assert(stores == 1);
    return record(__real_hlab_cas_put_file(store, path, size, ref, error), error);
}

int32_t __wrap_hlab_cas_contains(hlab_cas_store *store, const uint8_t *ref, uint8_t *present, hlab_cas_error **error) {
    assert(stores == 1);
    return record(__real_hlab_cas_contains(store, ref, present, error), error);
}

int32_t __wrap_hlab_cas_materialize_blob(hlab_cas_store *store, const uint8_t *ref, const uint8_t *dest, size_t size,
                                     uint8_t executable, hlab_cas_error **error) {
    assert(stores == 1);
    return record(__real_hlab_cas_materialize_blob(store, ref, dest, size, executable, error), error);
}

CAMLprim value dn_test_fail_next_blake3(value unit) {
    (void)unit;
    assert(!fail_next_blake3 && !owned_error);
    fail_next_blake3 = 1;
    return Val_unit;
}

CAMLprim value dn_test_ownership(value open) {
    assert(stores == Bool_val(open) && !owned_error && !fail_next_blake3);
    return Val_unit;
}

CAMLprim value dn_test_incompatible_abi(value enabled) {
    assert(!stores && !owned_error);
    incompatible_abi = Bool_val(enabled);
    return Val_unit;
}
