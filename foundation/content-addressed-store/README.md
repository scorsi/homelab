# content-addressed-store

An embedded Rust library for publishing, verifying and traversing immutable content-addressed
objects on a local Linux filesystem.

[`src/lib.rs`](src/lib.rs) provides instance creation, publication, verified reads, import,
materialization and closure traversal. A final error from a streamed read invalidates
all preceding bytes. The library needs neither an executable nor a service.

[`src/layout.rs`](src/layout.rs) defines instance creation, opening and paths.
[`src/publish.rs`](src/publish.rs) handles publication, deduplication and quarantine.
[`src/verify.rs`](src/verify.rs) implements verified reads, closure traversal and integrity scans.
[`src/filesystem.rs`](src/filesystem.rs) imports directories and materializes blobs and trees.
[`src/digest.rs`](src/digest.rs) exposes the digest interface used by object identity,
stream hashing and the C adapter.

Directory import uses only the source file's owner-execute bit (`0o100`). Reimporting
a tree that previously contained files marked executable solely by group or other execute
bits yields a different tree id. Existing instances keep their valid, unchanged trees;
no migration is provided.

- [`docs/canonical.md`](docs/canonical.md): identity, wire bytes and known-answer vectors.
- [`docs/store.md`](docs/store.md): publication, recovery and local storage layout.
- [`include/hlab-cas.h`](include/hlab-cas.h): the C ABI for non-Rust consumers.
- [`tests/`](tests/): canonical vectors, Rust unit and process tests, a C caller, source replay,
  and `cas-test-tool`, the executable that drives the library for those tests. It is never
  installed.

## Build and check

[`build.sexp`](build.sexp) declares the store's targets for `hlab-build`.
There are no third-party crates. On x86_64 Linux, fetch the pinned Rust and Zig with
`bootstrap/tools/fetch.sh "$work" rust-x86_64-linux zig-x86_64-linux` (see
[the bootstrap](../../bootstrap/README.md)); the printed run directory provides `rust/run.sh`,
`zig/run.sh` and `glibc-runtime/env.sh`. From a private work directory, set `repo` and `run` to the
absolute checkout and run paths:

```sh
"$repo/foundation/content-addressed-store/build" "$run" "$PWD/dist"
"$repo/foundation/content-addressed-store/tests/check" "$run" "$PWD/verify"
"$repo/foundation/content-addressed-store/tests/source-replay.sh" "$PWD/dist/cas-test-tool" "$PWD/verify"
```

`write-linker` writes the linker driver both scripts give `rustc`: the pinned `zig cc` for the
pinned glibc runtime.

`build` requires a new output directory and prints the static library and test tool paths.
Keep the test tool at that location: its ELF interpreter points at the private
glibc runtime in `OUT/runtime`. `tests/check` runs the Rust tests, compares the canonical
table with its fixture, replays the process tests against the test tool and links a C
caller against `libcontent_addressed_store.a`.

## Link a C or OCaml caller

`build.sexp` exports two public aliases for the C ABI: `content-addressed-store:archive`
provides `libcontent_addressed_store.a`, a C ABI static archive, and
`content-addressed-store:header` provides `hlab-cas.h`, a C header. Consumers built by
`hlab-build` declare the aliases they need and use the mounted artifacts, not paths into
this checkout. The header target needs no toolchain or action.

For a manual build, compile the caller or OCaml stubs against `include/hlab-cas.h`. Link
those objects first, then the store's archive and the system libraries. With an absolute `$caller_object`:

```sh
GLIBC_RUNTIME_DIR=$run/glibc-runtime
. "$GLIBC_RUNTIME_DIR/env.sh"
"$run/zig/run.sh" cc -target "$GLIBC_TARGET" \
    -Xlinker --dynamic-linker -Xlinker "$GLIBC_LOADER" -Xlinker -rpath -Xlinker "$GLIBC_LIBDIR" \
    "$caller_object" "$PWD/dist/libcontent_addressed_store.a" \
    -lunwind -lutil -lrt -pthread -lm -ldl -o "$PWD/caller"
```

`-lunwind` uses Zig's bundled LLVM unwinder instead of a host `libgcc_s`; the C driver
also supplies libc. For `ocamlopt`, pass the archive and these libraries to its pinned
Zig C driver in that order. The library spawns no processes.

Use the matching release function for every handle. The archive uses
`panic=unwind`; the fallible entry points catch panics and report an I/O error on an
unexpected internal panic. ABI version 3 adds `hlab_cas_store_create`: pass the absolute
path and all three values (`1`, `b3`, `none`) explicitly. The parent must exist and the
instance path must not exist. `hlab_cas_store_open` only opens an existing instance.

`hlab_cas_blake3` writes a complete BLAKE3-256 digest on success
and leaves the digest buffer unchanged on error. NULL input is allowed only with
zero length, and the digest buffer is required. Handle and diagnostic allocations
are fallible, with a static error object when error allocation itself fails.
Infallible standard library allocations can still abort the process on allocator
exhaustion.

## Test tool

Commands do not discover an instance or change a pin. A reference (`REF`) is one argument:
`kind,decimal-size,b3:lowercase-hex`. Sizes count canonical bytes.

| Invocation after `cas-test-tool` | Result |
|---|---|
| `create ROOT 1 b3 none` | Create a new instance with all configuration values explicit. |
| `put-blob ROOT FILE` | Publish file bytes; print the typed reference. |
| `import ROOT DIR` | Publish a directory bottom-up; print the root tree reference. |
| `read ROOT REF` | Write verified canonical bytes to stdout. |
| `materialize ROOT REF DEST writable\|readonly` | Recreate a tree at a new destination. |
| `closure ROOT REF` | Print one reference per reachable typed object, root included, in unspecified order. |
| `verify ROOT check\|quarantine` | Check the instance, reporting inconsistencies and temporary leftovers. Only `quarantine` requests mutation. |
| `hash-blob` | Read stdin and print its plain blob id without an instance. |
