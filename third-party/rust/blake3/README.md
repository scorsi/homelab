# blake3 1.8.9

- Origin: <https://static.crates.io/crates/blake3/blake3-1.8.9.crate>
- Verification (2026-12-15): downloaded the archive and the [crates.io sparse index entry](https://index.crates.io/bl/ak/blake3)
  over HTTPS. `sha256sum` on the archive matched the `cksum` for `blake3` `1.8.9`,
  recorded in [`archive.sha256`](archive.sha256).
- Licence (`Cargo.toml`): `CC0-1.0 OR Apache-2.0 OR Apache-2.0 WITH LLVM-exception`.

Needed target on `x86_64-unknown-linux-gnu`: Rust `rlib` named `blake3` from
`src/lib.rs`, edition 2024. Set `--cfg 'feature="std"'` and `--cfg 'feature="pure"'`.
In `build.rs`, x86_64 with `pure` selects the Rust intrinsics and skips AVX-512
regardless of C compiler support, so set exactly these probe cfgs:
`--cfg blake3_sse2_rust`, `--cfg blake3_sse41_rust`, `--cfg blake3_avx2_rust`.
Build for the baseline target: the library dispatches to SIMD at runtime.

The target needs only these direct `--extern` edges:

- [`arrayvec`](../arrayvec/README.md) (no features).
- [`cfg_if`](../cfg-if/README.md) (no features).
- [`constant_time_eq`](../constant_time_eq/README.md) (`std` enabled by BLAKE3's `std`).
- [`cpufeatures`](../cpufeatures/README.md) (x86/x86_64 only; no features).

No optional or development dependency is selected. `cc` is only used by `build.rs`.
