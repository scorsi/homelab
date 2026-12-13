/* Only the test executable wraps the ABI, counting objects owned by the caller. */
#undef NDEBUG
#include <assert.h>
#include <caml/mlvalues.h>
#include "hlab-cas.h"

static int stores, errors;

int32_t __real_hlab_cas_store_open(const uint8_t *, size_t, hlab_cas_store **, hlab_cas_error **);
void __real_hlab_cas_store_close(hlab_cas_store *);
void __real_hlab_cas_error_free(hlab_cas_error *);
int32_t __real_hlab_cas_hash_file(const uint8_t *, size_t, uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_put_file(hlab_cas_store *, const uint8_t *, size_t, uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_contains(hlab_cas_store *, const uint8_t *, uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_materialize_blob(hlab_cas_store *, const uint8_t *, const uint8_t *, size_t,
                                     uint8_t, hlab_cas_error **);

static int32_t record(int32_t status, hlab_cas_error **error) {
    assert(errors == 0 && error);
    if (status != HLAB_CAS_OK) {
        assert(*error);
        ++errors;
    } else {
        assert(!*error);
    }
    return status;
}

int32_t __wrap_hlab_cas_store_open(const uint8_t *path, size_t size, hlab_cas_store **store, hlab_cas_error **error) {
    int32_t status = record(__real_hlab_cas_store_open(path, size, store, error), error);
    if (status == HLAB_CAS_OK) {
        assert(*store && stores == 0);
        ++stores;
    }
    return status;
}

void __wrap_hlab_cas_store_close(hlab_cas_store *store) {
    assert(store && stores == 1 && errors == 0);
    --stores;
    __real_hlab_cas_store_close(store);
}

void __wrap_hlab_cas_error_free(hlab_cas_error *error) {
    assert(error && errors == 1);
    --errors;
    __real_hlab_cas_error_free(error);
}

int32_t __wrap_hlab_cas_hash_file(const uint8_t *path, size_t size, uint8_t *ref, hlab_cas_error **error) {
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

CAMLprim value dn_test_ownership(value open) {
    assert(stores == Bool_val(open) && errors == 0);
    return Val_unit;
}
