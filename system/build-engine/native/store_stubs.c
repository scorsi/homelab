#include <inttypes.h>
#include <stdio.h>
#include <string.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

#include "hlab-cas.h"

#define DATA(v) ((const uint8_t *)String_val(v))
#define SPAN(v) DATA(v), caml_string_length(v)
#define STORE(v) ((hlab_cas_store *)Nativeint_val(v))

static void raise_store_error(int32_t code, const char *message, size_t size) {
    value args[] = {Val_int(code), caml_alloc_initialized_string(size, message)};
    caml_raise_with_args(*caml_named_value("build-engine.store"), 2, args);
}

/* The version query is the only call allowed before checking the ABI. Every
   operation without a handle checks it; a handle can only come from open. */
static void require_compatible_abi(void) {
    uint32_t version = hlab_cas_abi_version();
    if (version != HLAB_CAS_ABI_VERSION) {
        char message[128];
        snprintf(message, sizeof message, "store ABI version mismatch: expected %" PRIu32
                 ", got %" PRIu32, (uint32_t)HLAB_CAS_ABI_VERSION, version);
        raise_store_error(HLAB_CAS_ERR_INVALID, message, strlen(message));
    }
}

static void failure(int32_t code, hlab_cas_error *error) {
    /* Copy the diagnostic before allocating any OCaml value: even an
       allocation failure while constructing the exception cannot leak it. */
    char copy[8192];
    size_t size = 0;
    if (error) {
        const uint8_t *data;
        hlab_cas_error_message(error, &data, &size);
        if (size > sizeof copy) size = sizeof copy;
        if (size) memcpy(copy, data, size);
        hlab_cas_error_free(error);
    }
    raise_store_error(code, copy, size);
}

static const uint8_t *reference(value ref) {
    if (caml_string_length(ref) != HLAB_CAS_REF_SIZE) caml_invalid_argument("store reference length");
    return DATA(ref);
}

CAMLprim value be_store_blake3(value input) {
    require_compatible_abi();
    uint8_t digest[HLAB_CAS_DIGEST_SIZE];
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_blake3(SPAN(input), digest, &error);
    if (code) failure(code, error);
    return caml_alloc_initialized_string(sizeof digest, (const char *)digest);
}

CAMLprim value be_store_hash_file(value path) {
    require_compatible_abi();
    uint8_t ref[HLAB_CAS_REF_SIZE];
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_hash_file(SPAN(path), ref, &error);
    if (code) failure(code, error);
    return caml_alloc_initialized_string(sizeof ref, (const char *)ref);
}

CAMLprim value be_store_create(value path, value version, value algorithm, value encoding) {
    require_compatible_abi();
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_store_create(SPAN(path), (uint32_t)Int32_val(version),
                                        SPAN(algorithm), SPAN(encoding), &error);
    if (code) failure(code, error);
    return Val_unit;
}

CAMLprim value be_store_open(value path) {
    CAMLparam1(path);
    CAMLlocal1(handle);
    require_compatible_abi();
    handle = caml_copy_nativeint(0);
    hlab_cas_store *store;
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_store_open(SPAN(path), &store, &error);
    if (code) failure(code, error);
    Nativeint_val(handle) = (intnat)store;
    CAMLreturn(handle);
}

CAMLprim value be_store_close(value handle) {
    hlab_cas_store_close(STORE(handle));
    Nativeint_val(handle) = 0;
    return Val_unit;
}

CAMLprim value be_store_put(value handle, value path) {
    uint8_t ref[HLAB_CAS_REF_SIZE];
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_put_file(STORE(handle), SPAN(path), ref, &error);
    if (code) failure(code, error);
    return caml_alloc_initialized_string(sizeof ref, (const char *)ref);
}

CAMLprim value be_store_contains(value handle, value ref) {
    uint8_t present;
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_contains(STORE(handle), reference(ref), &present, &error);
    if (code) failure(code, error);
    return Val_bool(present);
}

CAMLprim value be_store_materialize(value handle, value ref, value dest, value executable) {
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_materialize_blob(STORE(handle), reference(ref), SPAN(dest),
                                         Bool_val(executable), &error);
    if (code) failure(code, error);
    return Val_unit;
}
