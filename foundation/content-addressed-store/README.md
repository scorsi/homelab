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
- [`docs/store.md`](docs/store.md): publication, recovery, local storage layout and what the C ABI
  guarantees.
- [`include/hlab-cas.h`](include/hlab-cas.h): the C ABI for non-Rust consumers.
- [`ocaml/`](ocaml/): the OCaml binding of the C ABI (see [below](#ocaml-binding)).
- [`tests/`](tests/): canonical vectors, Rust unit and process tests, a C caller, the test of the
  OCaml binding and scenario modules. The executable that drives the
  library for the black-box checks is in
  [`content-addressed-store-testkit`](../content-addressed-store-testkit/README.md).

## Build and check

[`build.sexp`](build.sexp) declares the store's targets for `hlab-build`.
There are no third-party crates. On x86_64 Linux, use the
[bootstrap](../../bootstrap/README.md#build-the-bootstrap-chain) to provide the first engine and
the pinned Rust, OCaml, Zig and C runtime. Set `repo` and `run` to the absolute checkout and bootstrap
run paths, `config` to a [build configuration](../../system/build-cli/docs/cli.md#configuration)
that names the toolchains of `run`, and `work` to a private absolute directory outside both, which
exists:

```sh
engine=$run/build-engine/hlab-build
"$engine" store-create --store "$work/store" --layout-version 1 --algorithm b3 --encoding none
"$engine" build --config "$config" --workspace "$repo" --store "$work/store" --index "$work/index" \
    --scratch "$work/scratch" --trace "$work/trace" --out "$work/out" --product content-addressed-store
mkdir "$work/ownership"
(cd "$work/ownership" && env -i PATH="$PATH" LC_ALL=C \
    "$work/out/content-addressed-store-testkit/ownership/ownership")
```

The build runs and caches the Rust tests (`content-addressed-store:test`), the C ABI caller
(`content-addressed-store:caller`) and the test of the OCaml binding
(`content-addressed-store:ocaml-binding-test`). The caller and the binding's test use the same
local `archive` target that the project exports to other projects. The last command runs [the
one check that is neither a build action nor a scenario](docs/scenarios.md#the-one-native-case-ownership):
import ignores the owner and group of a file. It prints one line, `PASS import ignores owner and
group`, and fails on a host that cannot map subordinate IDs. **Nothing starts it: it is run by
hand, by whoever changes what it checks**, and [is to be carried to the test
system](docs/scenarios.md#to-be-carried). The program and the
restored `content-addressed-store-testkit:tool` are not installed, and need the pinned glibc
runtime at its original path in `RUN`.

The [test command](../../system/test-cli/docs/cli.md) runs the
[scenarios](docs/scenarios.md) declared in [`test.sexp`](test.sexp). They cover the published
canonical table and fixture digests, source replay, caller replays and the other black-box
process checks.

## OCaml binding

`content-addressed-store:ocaml-binding` is a public OCaml library with C stubs over the C ABI,
for the programs of the repository written in OCaml, the
[build engine](../../system/build-engine/README.md) among them. A program links it without
linking the engine. It also links `content-addressed-store:archive`, with the C linker flags
that a Rust static archive needs.

| Module | Holds |
|---|---|
| [`Store`](ocaml/store.mli) | Instances and their operations. The interface states what the binding releases and which errors it raises. |
| [`Cas_ref`](ocaml/cas_ref.mli) | References to blobs, trees and nodes, in their wire and text forms. |
| [`Blake3_digest`](ocaml/blake3_digest.mli) | A raw BLAKE3-256 digest. |

Its sources are the one part of this project that is not Rust. This is an explicit exception
to one language per project: a library that exports an ABI may hold the binding of its OCaml
consumers, so that the binding changes together with the header it follows. The `archive` and
`header` exports do not depend on it and link no OCaml runtime.
[`tests/binding.ml`](tests/binding.ml) checks its results, its errors and what it releases, with
[`tests/ownership.c`](tests/ownership.c), which wraps the C ABI in that test executable to count
the store's objects and to inject faults.

## Link a C or OCaml caller

`build.sexp` declares two public exports for the C ABI: `content-addressed-store:archive`
provides `libcontent_addressed_store.a`, a C ABI static archive, and
`content-addressed-store:header` provides `hlab-cas.h`, a C header. Consumers built by
`hlab-build` link those targets by name and use the mounted artifacts, not paths into
this checkout. The header target needs no toolchain or action.

For a manual link, compile the caller or OCaml stubs against `include/hlab-cas.h`. Link
those objects first, then the store's archive and the system libraries. Set `store_out` to
`out/content-addressed-store` inside the printed evidence directory, and use an absolute
`caller_object`:

```sh
GLIBC_RUNTIME_DIR=$run/glibc-runtime
. "$GLIBC_RUNTIME_DIR/env.sh"
"$run/zig/run.sh" cc -target "$GLIBC_TARGET" \
    -Xlinker --dynamic-linker -Xlinker "$GLIBC_LOADER" -Xlinker -rpath -Xlinker "$GLIBC_LIBDIR" \
    "$caller_object" "$store_out/archive/libcontent_addressed_store.a" \
    -lunwind -lutil -lrt -pthread -lm -ldl -o "$PWD/caller"
```

`-lunwind` uses Zig's bundled LLVM unwinder instead of a host `libgcc_s`; the C driver
also supplies libc. For `ocamlopt`, pass the archive and these libraries to its pinned
Zig C driver in that order. The library spawns no processes.

Use the matching release function for every handle, error object, byte buffer and tree. The
archive uses `panic=unwind`; the fallible entry points catch panics and report an I/O error on
an unexpected internal panic. ABI version 3 adds `hlab_cas_store_create`: pass the absolute
path and all three values (`1`, `b3`, `none`) explicitly. The parent must exist and the
instance path must not exist. `hlab_cas_store_open` only opens an existing instance.

ABI version 4 adds `hlab_cas_put_tree`, `hlab_cas_put_node`, `hlab_cas_read_node`,
`hlab_cas_closure` and `hlab_cas_materialize_tree`, with byte buffers that the store allocates
and the caller releases with `hlab_cas_bytes_free`. It also adds `HLAB_CAS_ERR_MISSING` for an
absent object: `hlab_cas_materialize_blob` returns it where version 3 returned
`HLAB_CAS_ERR_IO`.

ABI version 5 adds `hlab_cas_read_tree`, which reads one verified tree, and the tree objects
that the store allocates: `hlab_cas_tree_entries` gives their entries, in the structure that
`hlab_cas_put_tree` takes, and `hlab_cas_tree_free` releases them. Every version 4 function
keeps its signature and its behaviour. [`docs/store.md`](docs/store.md#c-abi-version-5) states
what each operation guarantees, including the order of a closure, why a tree is read one level
at a time and the shape of the materialization errors.

`hlab_cas_blake3` writes a complete BLAKE3-256 digest on success
and leaves the digest buffer unchanged on error. NULL input is allowed only with
zero length, and the digest buffer is required. Handle and diagnostic allocations
are fallible, with a static error object when error allocation itself fails.
Infallible standard library allocations can still abort the process on allocator
exhaustion.

## Test tool

[`content-addressed-store-testkit`](../content-addressed-store-testkit/README.md) provides
`cas-test-tool`, the executable that drives the library for tests, and documents its commands.
