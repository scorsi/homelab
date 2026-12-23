/* Only the test executable wraps the ABI, counting objects owned by the caller. */
#undef NDEBUG
#include <assert.h>
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/mlvalues.h>
#include "hlab-cas.h"

static int stores;
static hlab_cas_error *owned_error;
static hlab_cas_bytes *owned_bytes[2];
static hlab_cas_bytes *malformed_bytes;
static hlab_cas_tree *owned_tree, *malformed_tree;
static int errors_returned, errors_freed;
static int bytes_returned, bytes_freed;
static int trees_returned, trees_freed;
static int copies_until_oom, raise_on_copy;
static int tree_copies_until_oom;
static int fail_next_blake3;
static int incompatible_abi;

enum fault { NO_FAULT, REJECT_REFERENCE, MALFORMED_RESULT };
static enum fault next_fault;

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
int32_t __real_hlab_cas_put_tree(hlab_cas_store *, const hlab_cas_tree_entry *, size_t, uint8_t *,
                               hlab_cas_error **);
int32_t __real_hlab_cas_put_node(hlab_cas_store *, const uint8_t *, size_t, const uint8_t *, size_t,
                               uint8_t *, hlab_cas_error **);
int32_t __real_hlab_cas_read_node(hlab_cas_store *, const uint8_t *, hlab_cas_bytes **,
                                hlab_cas_bytes **, hlab_cas_error **);
int32_t __real_hlab_cas_read_tree(hlab_cas_store *, const uint8_t *, hlab_cas_tree **, hlab_cas_error **);
void __real_hlab_cas_tree_entries(const hlab_cas_tree *, const hlab_cas_tree_entry **, size_t *);
void __real_hlab_cas_tree_free(hlab_cas_tree *);
int32_t __real_hlab_cas_closure(hlab_cas_store *, const uint8_t *, hlab_cas_bytes **, hlab_cas_error **);
int32_t __real_hlab_cas_materialize_tree(hlab_cas_store *, const uint8_t *, const uint8_t *, size_t,
                                      uint8_t, hlab_cas_error **);
void __real_hlab_cas_bytes_data(const hlab_cas_bytes *, const uint8_t **, size_t *);
void __real_hlab_cas_bytes_free(hlab_cas_bytes *);
value __real_caml_alloc_initialized_string(mlsize_t, const char *);

static int32_t record(int32_t status, hlab_cas_error **error) {
    assert(!owned_error && error);
    if (status != HLAB_CAS_OK) {
        assert(*error);
        owned_error = *error;
        ++errors_returned;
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
    assert(store && stores == 1 && !owned_error && !owned_bytes[0] && !owned_bytes[1] && !owned_tree);
    --stores;
    __real_hlab_cas_store_close(store);
}

void __wrap_hlab_cas_error_free(hlab_cas_error *error) {
    assert(error && error == owned_error);
    owned_error = NULL;
    ++errors_freed;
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

int32_t __wrap_hlab_cas_put_tree(hlab_cas_store *store, const hlab_cas_tree_entry *entries, size_t count,
                               uint8_t *ref, hlab_cas_error **error) {
    assert(stores == 1);
    return record(__real_hlab_cas_put_tree(store, entries, count, ref, error), error);
}

int32_t __wrap_hlab_cas_put_node(hlab_cas_store *store, const uint8_t *refs, size_t count, const uint8_t *payload,
                               size_t size, uint8_t *ref, hlab_cas_error **error) {
    assert(stores == 1);
    return record(__real_hlab_cas_put_node(store, refs, count, payload, size, ref, error), error);
}

static enum fault take_fault(void) {
    enum fault fault = next_fault;
    next_fault = NO_FAULT;
    assert(stores == 1 && !owned_bytes[0] && !owned_bytes[1] && !malformed_bytes && !owned_tree);
    return fault;
}

static void record_buffers(hlab_cas_bytes *refs, hlab_cas_bytes *payload, enum fault fault) {
    assert(refs && refs != payload);
    owned_bytes[0] = refs;
    owned_bytes[1] = payload;
    bytes_returned += payload ? 2 : 1;
    if (fault == MALFORMED_RESULT) malformed_bytes = refs;
}

int32_t __wrap_hlab_cas_read_node(hlab_cas_store *store, const uint8_t *ref, hlab_cas_bytes **refs,
                                hlab_cas_bytes **payload, hlab_cas_error **error) {
    enum fault fault = take_fault();
    int32_t status = record(__real_hlab_cas_read_node(store, fault == REJECT_REFERENCE ? NULL : ref,
                                                   refs, payload, error), error);
    if (status == HLAB_CAS_OK) {
        assert(*payload);
        record_buffers(*refs, *payload, fault);
    }
    return status;
}

int32_t __wrap_hlab_cas_read_tree(hlab_cas_store *store, const uint8_t *ref, hlab_cas_tree **tree,
                                hlab_cas_error **error) {
    enum fault fault = take_fault();
    int32_t status = record(__real_hlab_cas_read_tree(store, fault == REJECT_REFERENCE ? NULL : ref,
                                                     tree, error), error);
    if (status == HLAB_CAS_OK) {
        assert(*tree);
        owned_tree = *tree;
        ++trees_returned;
        if (fault == MALFORMED_RESULT) malformed_tree = *tree;
    }
    return status;
}

void __wrap_hlab_cas_tree_entries(const hlab_cas_tree *tree, const hlab_cas_tree_entry **entries, size_t *count) {
    assert(!tree || tree == owned_tree);
    __real_hlab_cas_tree_entries(tree, entries, count);
    if (tree && copies_until_oom > 0) {
        /* One accessor exposes the entire array. Count the following OCaml
         * string copies, including those after the wrapper releases the tree. */
        tree_copies_until_oom = copies_until_oom;
        copies_until_oom = 0;
    }
    if (malformed_tree && tree == malformed_tree) {
        /* The fault is used with a one-entry tree. Keep the real tree owned
         * while substituting an entry with an unknown type. */
        static hlab_cas_tree_entry bad_entry;
        assert(!count || *count == 1);
        if (entries) {
            bad_entry = (*entries)[0];
            bad_entry.type = 4;
            *entries = &bad_entry;
        }
    }
}

void __wrap_hlab_cas_tree_free(hlab_cas_tree *tree) {
    if (tree) {
        assert(tree == owned_tree);
        owned_tree = malformed_tree = NULL;
        ++trees_freed;
    }
    __real_hlab_cas_tree_free(tree);
}

int32_t __wrap_hlab_cas_closure(hlab_cas_store *store, const uint8_t *ref, hlab_cas_bytes **refs,
                              hlab_cas_error **error) {
    enum fault fault = take_fault();
    int32_t status =
        record(__real_hlab_cas_closure(store, fault == REJECT_REFERENCE ? NULL : ref, refs, error), error);
    if (status == HLAB_CAS_OK) record_buffers(*refs, NULL, fault);
    return status;
}

int32_t __wrap_hlab_cas_materialize_tree(hlab_cas_store *store, const uint8_t *ref, const uint8_t *dest,
                                       size_t size, uint8_t writable, hlab_cas_error **error) {
    assert(stores == 1);
    return record(__real_hlab_cas_materialize_tree(store, ref, dest, size, writable, error), error);
}

void __wrap_hlab_cas_bytes_data(const hlab_cas_bytes *bytes, const uint8_t **data, size_t *len) {
    assert(bytes && (bytes == owned_bytes[0] || bytes == owned_bytes[1]));
    __real_hlab_cas_bytes_data(bytes, data, len);
    if (copies_until_oom > 0 && --copies_until_oom == 0) raise_on_copy = 1;
    if (bytes == malformed_bytes) {
        static const uint8_t bad_ref[HLAB_CAS_REF_SIZE] = {4};
        if (data) *data = bad_ref;
        if (len) *len = sizeof(bad_ref);
    }
}

value __wrap_caml_alloc_initialized_string(mlsize_t len, const char *data) {
    if (raise_on_copy || (tree_copies_until_oom > 0 && --tree_copies_until_oom == 0)) {
        raise_on_copy = 0;
        caml_raise_out_of_memory();
    }
    return __real_caml_alloc_initialized_string(len, data);
}

void __wrap_hlab_cas_bytes_free(hlab_cas_bytes *bytes) {
    if (bytes) {
        assert(bytes == owned_bytes[0] || bytes == owned_bytes[1]);
        owned_bytes[bytes == owned_bytes[0] ? 0 : 1] = NULL;
        if (bytes == malformed_bytes) malformed_bytes = NULL;
        ++bytes_freed;
    }
    __real_hlab_cas_bytes_free(bytes);
}

CAMLprim value dn_test_fail_next_blake3(value unit) {
    (void)unit;
    assert(!fail_next_blake3 && !owned_error);
    fail_next_blake3 = 1;
    return Val_unit;
}

CAMLprim value dn_test_ownership(value open) {
    assert(stores == Bool_val(open) && !owned_error && !fail_next_blake3);
    assert(!owned_bytes[0] && !owned_bytes[1] && !malformed_bytes && next_fault == NO_FAULT);
    assert(!owned_tree && !malformed_tree);
    assert(!copies_until_oom && !raise_on_copy && !tree_copies_until_oom);
    assert(errors_returned == errors_freed && bytes_returned == bytes_freed && trees_returned == trees_freed);
    return Val_unit;
}

CAMLprim value dn_test_ownership_delta(value open, value errors, value buffers, value trees) {
    dn_test_ownership(open);
    assert(errors_returned == Int_val(errors) && bytes_returned == Int_val(buffers) && trees_returned == Int_val(trees));
    errors_returned = errors_freed = bytes_returned = bytes_freed = 0;
    trees_returned = trees_freed = 0;
    return Val_unit;
}

static value set_fault(enum fault fault) {
    dn_test_ownership(Val_true);
    next_fault = fault;
    return Val_unit;
}

CAMLprim value dn_test_reject_cas_reference(value unit) {
    (void)unit;
    return set_fault(REJECT_REFERENCE);
}

CAMLprim value dn_test_malform_cas_result(value unit) {
    (void)unit;
    return set_fault(MALFORMED_RESULT);
}

CAMLprim value dn_test_fail_buffer_copy(value ordinal) {
    dn_test_ownership(Val_true);
    assert(Int_val(ordinal) == 1 || Int_val(ordinal) == 2);
    copies_until_oom = Int_val(ordinal);
    return Val_unit;
}

CAMLprim value dn_test_incompatible_abi(value enabled) {
    assert(!stores && !owned_error);
    incompatible_abi = Bool_val(enabled);
    return Val_unit;
}
