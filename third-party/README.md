# Third-party source pins

See [HOMELAB-ADR-0009](../adr/HOMELAB-ADR-0009-third-party-source-dependencies.md).

`rust/<crate>/` holds one pin per crate: `archive.url` and `archive.sha256` use
the [bootstrap pin format v1](../bootstrap/README.md#commands-and-toolchain-scripts),
and `README.md` records provenance and the Rust library recipe. The archive
manifest names the private download `archive.crate` independently of the URL.

## Fetch pinned crates

```sh
third-party/fetch.sh "$work" third-party/rust/arrayvec third-party/rust/blake3 \
    third-party/rust/cfg-if third-party/rust/constant_time_eq third-party/rust/cpufeatures
```

Pass the private work directory and each pin directory explicitly. Relative pin
paths are relative to the caller. Use the bootstrap's Linux prerequisites,
with GNU `tar` and its `gzip` helper for `.crate` archives. The work directory
must be outside the checkout, with a trusted parent and trusted existing
contents.

The fetcher shares the bootstrap's `WORK/cache/sha256/<digest>` archive cache.
It checks the SHA-256 of a private copy even on a cache hit and refuses a
mismatch before inspecting the archive. Only gzip tar archives with one
top-level directory, regular files and directories are supported. Link entries,
special files, absolute paths and dot components are rejected; path components
use only ASCII letters, digits, `.`, `_`, `+` and `-`.

Each invocation extracts into a fresh private `WORK/run.*` directory. For each
archive, it strips the top-level directory and publishes the sources at
`WORK/run.*/third-party/<digest>` by renaming a temporary sibling without
replacing any existing tree. Pass a digest only once per invocation. On success
the command prints one absolute source root per pin on standard output, in
argument order. A rerun verifies the archive cache and extracts again; previous
source trees are never reused. Remove unwanted run directories to reclaim space.

`third-party/tests/fetch-check.sh WORK` checks local fixtures, including cache
reuse, corrupt archives and escaping archive members, on a restricted `PATH`.

## Candidate dependencies

No third-party source is built or linked yet: the build engine has no source root for unpacked
archives, and `third-party/` is interim until the package manager pins sources under `packages/`
(see the [ADR register](../adr/README.md)). Each candidate evaluated for the build foundations
has an outcome:

| Candidate | Use | Outcome | Reason |
|---|---|---|---|
| `blake3` (Rust), with `arrayvec`, `cfg-if`, `constant_time_eq`, `cpufeatures` | Store digest | Deferred | Pinned above. A direct `rustc` prototype passed the official vectors at about ten times the current throughput with identical references, but integration needs an external source root in the build engine, and the store's own implementation now only hashes action bytes, inputs and toolchain glue. The official vectors in `foundation/content-addressed-store/tests/blake3-official.tsv` keep checking the current implementation. |
| `rustix` (Rust) | Store's Linux system calls | Deferred | Same missing source root. The unsafe surface it would replace is confined to `foundation/content-addressed-store/src/linux.rs`. |
| `proptest` (Rust, test only) | Store codec properties | Deferred | Same missing source root, and its `std` feature pulls in eleven to thirteen crates. A seeded, reproducible mutator in `tests/canonical.rs` already covers decoder mutations and round trips. |
| `qcheck-core` (OCaml, test only) | Graph and codec properties | Deferred | Same missing source root; it needs no build-time probe and could be adopted with it. |
| `cmdliner` (OCaml) | `hlab-build` command line | Deferred | Same missing source root. Adopting it must replace, not wrap, the existing parser in `system/build-cli/src/arguments.ml`. |
| Menhir (OCaml) | Common-language reader | Deferred | Same missing source root, and its generator is built in two stages with `ocamllex` and `ocamlyacc`, which the pinned OCaml toolchain does not install. The hand-written reader keeps the symbol and string distinction, located diagnostics and evaluation budgets. |
| Zarith (OCaml) | Exact arithmetic in the common language | Deferred | Same missing source root, and it requires GMP, a separately configured C library with static-linking obligations under the LGPL. The language's exact integers and rationals are implemented in `foundation/sexp-lang/src/sexp_number.ml` within the evaluation budget, with unchanged semantics. |
