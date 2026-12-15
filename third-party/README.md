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
