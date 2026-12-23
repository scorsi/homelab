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
#define BYTES(v) ((hlab_cas_bytes *)Nativeint_val(v))
#define TREE(v) ((hlab_cas_tree *)Nativeint_val(v))
#define ERROR(v) ((hlab_cas_error *)Nativeint_val(v))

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

/* What the store allocates lives in slots that OCaml creates before the call and empties on
   every way out. A stub that fills a slot allocates nothing in the OCaml heap once the store
   has answered, so no exception can separate an object of the store from its release. */
CAMLprim value be_store_slot(value unit) {
    (void)unit;
    return caml_copy_nativeint(0);
}

/* Hand a failure of the store to OCaml through the error slot of the call. Raising a constant
   exception allocates nothing; OCaml then reads the code and the complete message from the
   slot. The store gives an error object with every nonzero status, since one was requested. */
static void failure(value slot, hlab_cas_error *error) {
    Nativeint_val(slot) = (intnat)error;
    caml_raise_constant(*caml_named_value("build-engine.store-failure"));
}

CAMLprim value be_store_error_code(value slot) {
    return Val_int(hlab_cas_error_code(ERROR(slot)));
}

CAMLprim value be_store_error_message(value slot) {
    const uint8_t *data;
    size_t size;
    hlab_cas_error_message(ERROR(slot), &data, &size);
    return caml_alloc_initialized_string(size, (const char *)data);
}

CAMLprim value be_store_error_free(value slot) {
    hlab_cas_error *error = ERROR(slot);
    if (error) {
        Nativeint_val(slot) = 0;
        hlab_cas_error_free(error);
    }
    return Val_unit;
}

static const uint8_t *reference(value ref) {
    if (caml_string_length(ref) != HLAB_CAS_REF_SIZE) caml_invalid_argument("store reference length");
    return DATA(ref);
}

CAMLprim value be_store_blake3(value input, value failed) {
    require_compatible_abi();
    uint8_t digest[HLAB_CAS_DIGEST_SIZE];
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_blake3(SPAN(input), digest, &error);
    if (code) failure(failed, error);
    return caml_alloc_initialized_string(sizeof digest, (const char *)digest);
}

CAMLprim value be_store_hash_file(value path, value failed) {
    require_compatible_abi();
    uint8_t ref[HLAB_CAS_REF_SIZE];
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_hash_file(SPAN(path), ref, &error);
    if (code) failure(failed, error);
    return caml_alloc_initialized_string(sizeof ref, (const char *)ref);
}

CAMLprim value be_store_create(value path, value version, value algorithm, value encoding,
                                value failed) {
    require_compatible_abi();
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_store_create(SPAN(path), (uint32_t)Int32_val(version),
                                        SPAN(algorithm), SPAN(encoding), &error);
    if (code) failure(failed, error);
    return Val_unit;
}

CAMLprim value be_store_open(value path, value failed) {
    CAMLparam2(path, failed);
    CAMLlocal1(handle);
    require_compatible_abi();
    handle = caml_copy_nativeint(0);
    hlab_cas_store *store;
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_store_open(SPAN(path), &store, &error);
    if (code) failure(failed, error);
    Nativeint_val(handle) = (intnat)store;
    CAMLreturn(handle);
}

CAMLprim value be_store_close(value handle) {
    hlab_cas_store_close(STORE(handle));
    Nativeint_val(handle) = 0;
    return Val_unit;
}

CAMLprim value be_store_put(value handle, value path, value failed) {
    uint8_t ref[HLAB_CAS_REF_SIZE];
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_put_file(STORE(handle), SPAN(path), ref, &error);
    if (code) failure(failed, error);
    return caml_alloc_initialized_string(sizeof ref, (const char *)ref);
}

CAMLprim value be_store_contains(value handle, value ref, value failed) {
    uint8_t present;
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_contains(STORE(handle), reference(ref), &present, &error);
    if (code) failure(failed, error);
    return Val_bool(present);
}

CAMLprim value be_store_materialize(value handle, value ref, value dest, value executable,
                                     value failed) {
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_materialize_blob(STORE(handle), reference(ref), SPAN(dest),
                                         Bool_val(executable), &error);
    if (code) failure(failed, error);
    return Val_unit;
}

CAMLprim value be_store_materialize_tree(value handle, value ref, value dest, value writable,
                                          value failed) {
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_materialize_tree(STORE(handle), reference(ref), SPAN(dest),
                                             Bool_val(writable), &error);
    if (code) failure(failed, error);
    return Val_unit;
}

/* The entry array lives in a string block of the OCaml heap, whose first byte is word-aligned. */
_Static_assert(_Alignof(hlab_cas_tree_entry) <= sizeof(value), "entry alignment exceeds a heap word");
/* No OCaml array is long enough for the size of its entry array to overflow. */
_Static_assert(Max_wosize <= SIZE_MAX / sizeof(hlab_cas_tree_entry), "entry array size overflows");

/* Each entry is (name, type, data): data is a reference, or the target of a symlink. The
   binding owns no memory here: the collector reclaims the array on every way out. */
CAMLprim value be_store_put_tree(value handle, value entries, value failed) {
    CAMLparam3(handle, entries, failed);
    CAMLlocal1(storage);
    mlsize_t count = Wosize_val(entries);
    for (mlsize_t i = 0; i < count; ++i) {
        value entry = Field(entries, i);
        if (Int_val(Field(entry, 1)) != HLAB_CAS_ENTRY_SYMLINK) reference(Field(entry, 2));
    }
    /* The last allocation before the store answers: it may move every block, so each pointer
       into the heap is taken after it, and nothing allocates until the store has returned. */
    storage = caml_alloc_string(count * sizeof(hlab_cas_tree_entry));
    hlab_cas_tree_entry *described = count ? (void *)Bytes_val(storage) : NULL;
    for (mlsize_t i = 0; i < count; ++i) {
        value entry = Field(entries, i), data = Field(entry, 2);
        int symlink = Int_val(Field(entry, 1)) == HLAB_CAS_ENTRY_SYMLINK;
        described[i] = (hlab_cas_tree_entry){
            .name = DATA(Field(entry, 0)),
            .name_len = caml_string_length(Field(entry, 0)),
            .ref = symlink ? NULL : DATA(data),
            .target = symlink ? DATA(data) : NULL,
            .target_len = symlink ? caml_string_length(data) : 0,
            .type = (uint8_t)Int_val(Field(entry, 1)),
        };
    }
    uint8_t ref[HLAB_CAS_REF_SIZE];
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_put_tree(STORE(handle), described, count, ref, &error);
    if (code) failure(failed, error);
    CAMLreturn(caml_alloc_initialized_string(sizeof ref, (const char *)ref));
}

/* `refs` is the concatenation of whole references. */
CAMLprim value be_store_put_node(value handle, value refs, value payload, value failed) {
    uint8_t ref[HLAB_CAS_REF_SIZE];
    hlab_cas_error *error = NULL;
    if (caml_string_length(refs) % HLAB_CAS_REF_SIZE) caml_invalid_argument("store reference length");
    int32_t code = hlab_cas_put_node(STORE(handle), DATA(refs),
                                     caml_string_length(refs) / HLAB_CAS_REF_SIZE,
                                     SPAN(payload), ref, &error);
    if (code) failure(failed, error);
    return caml_alloc_initialized_string(sizeof ref, (const char *)ref);
}


CAMLprim value be_store_bytes_contents(value slot) {
    const uint8_t *data;
    size_t size;
    hlab_cas_bytes_data(BYTES(slot), &data, &size);
    return caml_alloc_initialized_string(size, (const char *)data);
}

CAMLprim value be_store_bytes_free(value slot) {
    hlab_cas_bytes *bytes = BYTES(slot);
    if (bytes) {
        Nativeint_val(slot) = 0;
        hlab_cas_bytes_free(bytes);
    }
    return Val_unit;
}

CAMLprim value be_store_read_node(value handle, value ref, value refs_slot, value payload_slot,
                                   value failed) {
    hlab_cas_bytes *refs, *payload;
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_read_node(STORE(handle), reference(ref), &refs, &payload, &error);
    if (code) failure(failed, error);
    Nativeint_val(refs_slot) = (intnat)refs;
    Nativeint_val(payload_slot) = (intnat)payload;
    return Val_unit;
}

CAMLprim value be_store_read_tree(value handle, value ref, value tree_slot, value failed) {
    hlab_cas_tree *tree;
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_read_tree(STORE(handle), reference(ref), &tree, &error);
    if (code) failure(failed, error);
    Nativeint_val(tree_slot) = (intnat)tree;
    return Val_unit;
}

/* Whether an entry has the fields of its type, so that each pointer it needs can be read. The
   kind of a reference is checked in OCaml. */
static int well_formed(const hlab_cas_tree_entry *entry) {
    if (!entry->name || entry->type > HLAB_CAS_ENTRY_SYMLINK) return 0;
    if (entry->type == HLAB_CAS_ENTRY_SYMLINK) return !entry->ref && entry->target;
    return entry->ref && !entry->target && !entry->target_len;
}

/* Copy every entry as (name, type, data), the form that be_store_put_tree takes. The entries
   are outside the OCaml heap: no allocation here moves them. An exception leaves the tree in
   its slot, which OCaml empties. */
CAMLprim value be_store_tree_entries(value slot) {
    CAMLparam1(slot);
    CAMLlocal4(result, copy, name, data);
    const hlab_cas_tree_entry *entries;
    size_t count;
    hlab_cas_tree_entries(TREE(slot), &entries, &count);
    result = caml_alloc(count, 0);
    for (size_t i = 0; i < count; ++i) {
        const hlab_cas_tree_entry *entry = &entries[i];
        int valid = well_formed(entry), symlink = entry->type == HLAB_CAS_ENTRY_SYMLINK;
        if (!valid) {
            name = data = caml_alloc_string(0);
        } else {
            name = caml_alloc_initialized_string(entry->name_len, (const char *)entry->name);
            data = symlink
                ? caml_alloc_initialized_string(entry->target_len, (const char *)entry->target)
                : caml_alloc_initialized_string(HLAB_CAS_REF_SIZE, (const char *)entry->ref);
        }
        copy = caml_alloc_small(3, 0);
        Field(copy, 0) = name;
        Field(copy, 1) = Val_int(valid ? entry->type : -1);
        Field(copy, 2) = data;
        Store_field(result, i, copy);
    }
    CAMLreturn(result);
}

CAMLprim value be_store_tree_free(value slot) {
    hlab_cas_tree *tree = TREE(slot);
    if (tree) {
        Nativeint_val(slot) = 0;
        hlab_cas_tree_free(tree);
    }
    return Val_unit;
}

CAMLprim value be_store_closure(value handle, value root, value refs_slot, value failed) {
    hlab_cas_bytes *refs;
    hlab_cas_error *error = NULL;
    int32_t code = hlab_cas_closure(STORE(handle), reference(root), &refs, &error);
    if (code) failure(failed, error);
    Nativeint_val(refs_slot) = (intnat)refs;
    return Val_unit;
}
