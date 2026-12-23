/*
 * Content-addressed store C ABI, version 5. Version 5 adds the reading of a tree:
 * hlab_cas_read_tree, and the trees allocated by the store, read with hlab_cas_tree_entries and
 * released with hlab_cas_tree_free. Every version 4 function keeps its signature and its
 * behaviour: a version 4 caller changes nothing but the version that it expects.
 *
 * Version 4 added the publication of trees and nodes, node reads, closures, tree
 * materialization, byte buffers allocated by the store and HLAB_CAS_ERR_MISSING. It kept every
 * version 3 signature and changed one behaviour: an absent object is HLAB_CAS_ERR_MISSING,
 * where hlab_cas_materialize_blob, the only version 3 function that could fail on one, returned
 * HLAB_CAS_ERR_IO.
 *
 * This hand-maintained header is the contract between the store and its non-Rust consumers. Every
 * buffer is a pointer and a length in bytes; paths are absolute and contain no NUL. A reference
 * is the 42-byte layout of docs/canonical.md: kind:u8 | size:u64 LE | algorithm:u8 | digest:32.
 * Messages write a reference in its text form, `KIND,SIZE,b3:DIGEST`: KIND is `blob`, `tree` or
 * `node`, SIZE is decimal without leading zeros and DIGEST is 64 lowercase hexadecimal digits.
 *
 * Every fallible function returns HLAB_CAS_OK or an error code. On error, if `out_error` is not
 * NULL, *out_error receives an error object that the caller releases with hlab_cas_error_free; on
 * success *out_error is left unchanged. On error no other output is written and the store leaves
 * nothing else for the caller to release. Objects allocated by the store are released only by the
 * matching hlab_cas_*_free or hlab_cas_store_close. An error object, a byte buffer and a tree
 * hold nothing of the handle of the call that returned them: each stays valid until its own
 * release, also after hlab_cas_store_close. A store handle is used by one thread at a time.
 * The store never calls back into its caller. A panic inside the store does not cross this
 * boundary: the function returns HLAB_CAS_ERR_IO.
 *
 * Arguments are checked before the instance is read or written, and a rejected argument is
 * HLAB_CAS_ERR_INVALID: a NULL store, a NULL output other than `out_error`, a NULL buffer with a
 * nonzero length, a path that is not absolute or contains NUL, a NULL reference or one whose
 * kind or algorithm tag is unknown, and what each function lists. A NULL buffer with a zero
 * length is an empty buffer. When HLAB_CAS_ERR_INVALID and other errors apply to one call, it is
 * the one reported; the order of the other codes is unspecified unless a function states it.
 */
#ifndef HLAB_CAS_H
#define HLAB_CAS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define HLAB_CAS_ABI_VERSION 5u
#define HLAB_CAS_REF_SIZE 42u
#define HLAB_CAS_DIGEST_SIZE 32u

enum {
    HLAB_CAS_OK = 0,
    HLAB_CAS_ERR_INVALID = 1, /* malformed argument, path or reference, or unsupported creation configuration */
    HLAB_CAS_ERR_IO = 2,      /* filesystem failure, incomplete or unsupported instance, unsupported file type */
    HLAB_CAS_ERR_CORRUPT = 3, /* detected corruption; the message names the object */
    HLAB_CAS_ERR_EXISTS = 4,  /* a destination that must be new already exists */
    HLAB_CAS_ERR_MEMORY = 5,  /* allocation failure that the store could report; see below */
    HLAB_CAS_ERR_MISSING = 6  /* a requested or referenced object is absent; the message names it */
};

/* How the two object errors name their object. REF is the text form of the reference that was
 * requested or followed, and the message ends where shown:
 *
 *   HLAB_CAS_ERR_MISSING   the message ends with `missing REF`
 *   HLAB_CAS_ERR_CORRUPT   the message ends with `corrupt REF`
 *
 * hlab_cas_materialize_tree appends the path that needs the object, and hlab_cas_closure has one
 * more HLAB_CAS_ERR_CORRUPT message; both are specified with those functions. The rest of every
 * message is written for people and may change.
 *
 * An object is absent when its file, or the shard directory that would hold it, does not exist.
 * A missing object namespace (`objects/blob`, `objects/tree` or `objects/node`) is not an absent
 * object: it is HLAB_CAS_ERR_IO. hlab_cas_contains reports an absent object through
 * *out_present, never as an error. */

/* HLAB_CAS_ERR_MEMORY does not cover every allocation. Allocation failures inside Rust's
 * standard library can still abort the consumer's process (CONTENT-ADDRESSED-STORE-ADR-0003),
 * and this contract does not say which allocations of a call are reported and which abort. */

/* The entry types of a tree, with the tags of docs/canonical.md. */
enum {
    HLAB_CAS_ENTRY_FILE = 0,       /* regular file; references a blob */
    HLAB_CAS_ENTRY_EXECUTABLE = 1, /* executable regular file; references a blob */
    HLAB_CAS_ENTRY_DIRECTORY = 2,  /* directory; references a tree */
    HLAB_CAS_ENTRY_SYMLINK = 3     /* symbolic link; holds its target and no reference */
};

typedef struct hlab_cas_store hlab_cas_store;
typedef struct hlab_cas_error hlab_cas_error;
typedef struct hlab_cas_bytes hlab_cas_bytes;
typedef struct hlab_cas_tree hlab_cas_tree;

/* One entry of a tree: of a tree to publish (hlab_cas_put_tree), or of a tree that was read
 * (hlab_cas_tree_entries). The fields have their natural C alignment. For each type they hold
 * this, in both directions:
 *
 *   type                        ref                                  target, target_len
 *   HLAB_CAS_ENTRY_FILE         HLAB_CAS_REF_SIZE bytes, kind blob   NULL, 0
 *   HLAB_CAS_ENTRY_EXECUTABLE   HLAB_CAS_REF_SIZE bytes, kind blob   NULL, 0
 *   HLAB_CAS_ENTRY_DIRECTORY    HLAB_CAS_REF_SIZE bytes, kind tree   NULL, 0
 *   HLAB_CAS_ENTRY_SYMLINK      NULL                                 1 to 4095 bytes without NUL
 *
 * To publish: the store reads the entry, and what it points to, during the call only. Padding
 * is ignored. A field that must be NULL or 0 is checked: another value is
 * HLAB_CAS_ERR_INVALID.
 *
 * Read: the store fills every field as the table says, the fields that a type does not use
 * with NULL and 0, and `type` with one of the four values. What `name`, `ref` and `target`
 * point to belongs to the tree that was read; no NUL follows a name or a target. The value of
 * padding is unspecified. */
typedef struct hlab_cas_tree_entry {
    const uint8_t *name; /* 1 to 255 bytes without NUL or '/', and neither "." nor ".." */
    size_t name_len;
    const uint8_t *ref;
    const uint8_t *target;
    size_t target_len;
    uint8_t type; /* one of HLAB_CAS_ENTRY_*; another value is HLAB_CAS_ERR_INVALID */
} hlab_cas_tree_entry;

uint32_t hlab_cas_abi_version(void);

/* Error objects. The message stays valid until hlab_cas_error_free and its pointer is never
 * NULL. With a NULL error the code is HLAB_CAS_ERR_INVALID, *message receives a non-NULL pointer
 * and *message_len receives 0. A pointer received with a length of 0 must not be dereferenced.
 * A NULL `message` or `message_len` is not written. hlab_cas_error_free(NULL) does nothing. */
int32_t hlab_cas_error_code(const hlab_cas_error *error);
void hlab_cas_error_message(const hlab_cas_error *error, const uint8_t **message, size_t *message_len);
void hlab_cas_error_free(hlab_cas_error *error);

/* Byte buffers that the store returns. The caller releases each one with hlab_cas_bytes_free.
 * The data stays valid until then and its pointer is never NULL, even for a length of 0. With
 * NULL bytes, *data receives a non-NULL pointer and *len receives 0. A pointer received with a
 * length of 0 must not be dereferenced. A NULL `data` or `len` is not written.
 * hlab_cas_bytes_free(NULL) does nothing. */
void hlab_cas_bytes_data(const hlab_cas_bytes *bytes, const uint8_t **data, size_t *len);
void hlab_cas_bytes_free(hlab_cas_bytes *bytes);

/* Trees that the store returns. The caller releases each one with hlab_cas_tree_free.
 *
 * hlab_cas_tree_entries gives the entries of a tree as one array: *entries receives the address
 * of its first element and *count the number of elements, 0 to 1,048,576. The elements are in
 * the stored order of the tree, which is the canonical one: strictly increasing by name, the
 * names compared as unsigned bytes, a proper prefix first. No two have the same name.
 *
 * The array and everything that its elements point to belong to the tree: they stay valid
 * until hlab_cas_tree_free, and the caller neither modifies nor releases them. Calling
 * hlab_cas_tree_entries again on the same tree gives the same array. The array pointer is
 * never NULL and is aligned for hlab_cas_tree_entry, even for a count of 0. With a NULL tree,
 * *entries receives such a pointer and *count receives 0. A pointer received with a count of 0
 * must not be dereferenced. A NULL `entries` or `count` is not written.
 * hlab_cas_tree_free(NULL) does nothing.
 *
 * The array and its count are a valid `entries` and `entry_count` of hlab_cas_put_tree: when
 * every object that the entries reference is in the instance, that call returns the reference
 * of the tree that was read. */
void hlab_cas_tree_entries(const hlab_cas_tree *tree, const hlab_cas_tree_entry **entries,
                           size_t *count);
void hlab_cas_tree_free(hlab_cas_tree *tree);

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

/* Write a verified blob to `dest`, which must not exist; `executable` is 0 or 1. A reference
 * whose kind is not blob is HLAB_CAS_ERR_INVALID. An existing `dest`, of any file type, is
 * HLAB_CAS_ERR_EXISTS: this is decided before the blob is read, so it is reported even when the
 * blob is absent or corrupt. An absent blob is HLAB_CAS_ERR_MISSING and a corrupt one
 * HLAB_CAS_ERR_CORRUPT; neither leaves a file at `dest`. */
int32_t hlab_cas_materialize_blob(hlab_cas_store *store, const uint8_t ref[HLAB_CAS_REF_SIZE],
                              const uint8_t *dest, size_t dest_len, uint8_t executable,
                              hlab_cas_error **out_error);

/* Publish a tree and return its reference, of kind tree. `entries` is an array of `entry_count`
 * entries in any order: the store sorts them by name, as unsigned bytes. With `entry_count` 0
 * the tree is the empty tree. Publishing the same entries again returns the same reference.
 *
 * HLAB_CAS_ERR_INVALID: more than 1,048,576 entries; an invalid name; two entries with the same
 * name; an unknown type; a reference of the wrong kind for its type; an invalid symlink target;
 * a field that must be NULL or 0 and is not.
 *
 * Every referenced blob and tree must already be in the instance. Before it publishes the tree,
 * the store reads each of them completely and verifies it, in the name order of the entries,
 * and stops at the first failure: an absent object is HLAB_CAS_ERR_MISSING and a corrupt one
 * HLAB_CAS_ERR_CORRUPT. Only the objects that the entries reference are checked, not what a
 * referenced tree references in turn. */
int32_t hlab_cas_put_tree(hlab_cas_store *store, const hlab_cas_tree_entry *entries, size_t entry_count,
                      uint8_t out_ref[HLAB_CAS_REF_SIZE], hlab_cas_error **out_error);

/* Publish a node and return its reference, of kind node. `refs` is `ref_count` references of
 * HLAB_CAS_REF_SIZE bytes each, one after the other, of any kinds: their order is kept and a
 * reference may appear several times. `payload` is opaque: the store never interprets it and
 * follows no reference written in it. Publishing the same node again returns the same reference.
 *
 * HLAB_CAS_ERR_INVALID: more than 65,536 references; a payload of more than 65,536 bytes.
 *
 * Every referenced object must already be in the instance. Before it publishes the node, the
 * store reads each of them completely and verifies it, in the order of `refs`, and stops at the
 * first failure: an absent object is HLAB_CAS_ERR_MISSING and a corrupt one
 * HLAB_CAS_ERR_CORRUPT. Only the objects that `refs` names are checked, not what they reference
 * in turn. */
int32_t hlab_cas_put_node(hlab_cas_store *store, const uint8_t *refs, size_t ref_count,
                      const uint8_t *payload, size_t payload_len,
                      uint8_t out_ref[HLAB_CAS_REF_SIZE], hlab_cas_error **out_error);

/* Read a verified node. On success *out_refs receives its references, HLAB_CAS_REF_SIZE bytes
 * each, one after the other in their stored order, and *out_payload receives its payload. Both
 * outputs are required, and each receives a buffer even when its data is empty: the caller
 * releases both. `out_refs` and `out_payload` that are the same pointer are a rejected argument,
 * HLAB_CAS_ERR_INVALID: one buffer could not be released. On error neither output is written
 * and no buffer is left to release.
 *
 * A reference whose kind is not node is HLAB_CAS_ERR_INVALID. An absent node is
 * HLAB_CAS_ERR_MISSING. A node whose stored bytes do not have the size and digest of `ref`, or
 * are not a canonical node, is HLAB_CAS_ERR_CORRUPT. The objects that the node references are
 * neither read nor checked. */
int32_t hlab_cas_read_node(hlab_cas_store *store, const uint8_t ref[HLAB_CAS_REF_SIZE],
                       hlab_cas_bytes **out_refs, hlab_cas_bytes **out_payload,
                       hlab_cas_error **out_error);

/* Read a verified tree: its own entries, one level. On success *out_tree receives a tree, which
 * the caller releases with hlab_cas_tree_free, even when the tree has no entry; its entries are
 * read with hlab_cas_tree_entries. `out_tree` is required. On error *out_tree is not written
 * and no tree is left to release.
 *
 * A reference whose kind is not tree is HLAB_CAS_ERR_INVALID. An absent tree is
 * HLAB_CAS_ERR_MISSING. A tree whose stored bytes do not have the size and digest of `ref`, or
 * are not a canonical tree (docs/canonical.md), is HLAB_CAS_ERR_CORRUPT: the stored bytes are
 * read and verified whole before anything is returned, and no entry comes from bytes that were
 * not. The two messages end with `missing REF` and `corrupt REF`, REF being `ref` in its text
 * form. They name no path: the store does not know by which path the caller reached the tree.
 *
 * One call reads one tree object. A directory entry gives the reference of another tree, which
 * the caller reads with another call when it needs it: a caller that walks a tree knows the
 * path of each entry that it follows, and reports that path with the object that the store
 * names. Nothing is listed recursively.
 *
 * The objects that the entries reference are neither read nor checked: the blob of a file
 * entry or the tree of a directory entry may be absent or corrupt, which the call that reads
 * or materializes that object reports. A symbolic link entry gives its stored target, which is
 * never resolved.
 *
 * The whole tree is in memory from its verification to hlab_cas_tree_free. A tree has at most
 * 1,048,576 entries, each with a name of at most 255 bytes and either a reference or a target
 * of at most 4,095 bytes: this bounds what one call returns. */
int32_t hlab_cas_read_tree(hlab_cas_store *store, const uint8_t ref[HLAB_CAS_REF_SIZE],
                       hlab_cas_tree **out_tree, hlab_cas_error **out_error);

/* Compute the closure of `root`, of any kind, through trees and nodes. On success *out_refs
 * receives the reference of every object that `root` reaches, `root` included, HLAB_CAS_REF_SIZE
 * bytes each, one after the other. Each object is listed once; two references name the same
 * object when their HLAB_CAS_REF_SIZE bytes are equal.
 *
 * The order is the first-seen order of a breadth-first traversal. The list starts with `root`.
 * The store then takes the listed references one by one, from the first. It reads and verifies
 * each tree or node and appends, in their stored order, the references it holds that are not
 * listed yet: for a tree, those of its file and directory entries in name order; for a node,
 * its references in order. A blob holds no reference.
 *
 * Blobs are listed but never opened, and their presence is not checked: the closure of a blob
 * reference is that reference alone, whether or not the blob is in the instance. A consumer that
 * needs the bytes of a blob has them verified when it reads or materializes that blob.
 *
 * An absent tree or node is HLAB_CAS_ERR_MISSING and a corrupt one HLAB_CAS_ERR_CORRUPT. Two
 * references met during the traversal, `root` included, that have the same digest and different
 * sizes are HLAB_CAS_ERR_CORRUPT too: that message ends with `conflicting sizes for b3:DIGEST`.
 *
 * These messages name the object only: neither the tree or node that references it, nor a path.
 * A consumer that must report which path needs an absent tree walks the trees itself with
 * hlab_cas_read_tree, or obtains the path from hlab_cas_materialize_tree when it writes the
 * tree. One that must report which node needs an absent node reads the nodes itself with
 * hlab_cas_read_node. */
int32_t hlab_cas_closure(hlab_cas_store *store, const uint8_t root[HLAB_CAS_REF_SIZE],
                     hlab_cas_bytes **out_refs, hlab_cas_error **out_error);

/* Write a verified tree to `dest`, which must not exist. `writable` is required and is 0 or 1.
 * The permission bits (st_mode & 07777) are these, whatever the umask:
 *
 *   writable   regular file   executable file   directory, `dest` included
 *   0          0444           0555              0555
 *   1          0644           0755              0755
 *
 * A symbolic link is created with its stored target, which is never resolved or followed. No
 * symbolic link is followed in `dest` either: one among its ancestors is HLAB_CAS_ERR_IO, as is
 * a missing parent directory. A reference whose kind is not tree, or a `writable` above 1, is
 * HLAB_CAS_ERR_INVALID.
 *
 * An existing `dest`, of any file type, is HLAB_CAS_ERR_EXISTS. This is decided before the root
 * tree is read, so an existing `dest` is reported even when the root tree is absent or corrupt,
 * or when `dest` is reached through a symbolic link among its ancestors. It is the only meaning
 * of that code here: the call has written nothing. The store creates `dest` itself and never
 * adopts an existing file. When the call fails with a code other than HLAB_CAS_ERR_EXISTS and
 * HLAB_CAS_ERR_INVALID, whatever exists at `dest` was therefore created by this call, with two
 * reservations.
 *
 * The store refuses only a `dest` that the process can look up. Under a directory that the
 * process may not search, the lookup fails with HLAB_CAS_ERR_IO: nothing has been written, and a
 * `dest` that exists there was not created by this call.
 *
 * The check and the creation are two steps, so the caller may rely on the statement only if
 * nothing else can create `dest` during the call. If `dest` appears between the two steps, the
 * creation still fails with HLAB_CAS_ERR_EXISTS, but a failure found before the creation, such
 * as an absent root tree, is reported although this call did not create that `dest`.
 *
 * The root tree is read and verified before `dest` is created. Entries are then written depth
 * first, in name order, and the first failure stops the operation. An entry appears under its
 * name only once its object is verified: a directory is created after its tree is read, and a
 * file is linked under its name after all its bytes are written and verified. On error, what is
 * already written stays at `dest` with unspecified permissions: materialize into a staging
 * location and discard it on error.
 *
 * One directory stays open for each level of the tree while its entries are written. A tree
 * with more levels than the open-file limit of the process (RLIMIT_NOFILE) leaves available
 * fails with HLAB_CAS_ERR_IO, and that message names no path.
 *
 * When an object is absent (HLAB_CAS_ERR_MISSING) or corrupt (HLAB_CAS_ERR_CORRUPT), nothing
 * exists at the path that needs it, and the message ends with
 *
 *   missing REF at "PATH"    or    corrupt REF at "PATH"
 *
 * REF is the text form of the object's reference. PATH is the path, relative to the root of the
 * tree, of the entry that references the object: the entry names from the root, joined by `/`.
 * For the root tree itself PATH is `.`, and `dest` is not created. In PATH a byte from 0x20 to
 * 0x7e is written as itself, except `"`, written as the two bytes `\"`, and `\`, written as the
 * two bytes `\\`. Any other byte is written as the four bytes `\xHH`, where HH is its value in
 * lowercase hexadecimal. For a missing blob whose entry is named `a"b`, then the byte 0x01, in
 * the directory `lib`:
 *
 *   materialize tree: missing blob,5,b3:DIGEST at "lib/a\"b\x01" */
int32_t hlab_cas_materialize_tree(hlab_cas_store *store, const uint8_t ref[HLAB_CAS_REF_SIZE],
                              const uint8_t *dest, size_t dest_len, uint8_t writable,
                              hlab_cas_error **out_error);

#ifdef __cplusplus
}
#endif

#endif
