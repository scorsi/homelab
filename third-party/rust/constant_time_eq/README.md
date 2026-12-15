# constant_time_eq 0.6.2

- Origin: <https://static.crates.io/crates/constant_time_eq/constant_time_eq-0.6.2.crate>
- Verification (2026-12-15): downloaded the archive and the [crates.io sparse index entry](https://index.crates.io/co/ns/constant_time_eq)
  over HTTPS. `sha256sum` on the archive matched the `cksum` for `constant_time_eq`
  `0.6.2`, recorded in [`archive.sha256`](archive.sha256).
- Licence (`Cargo.toml`): `CC0-1.0 OR MIT-0 OR Apache-2.0`.

Needed target on `x86_64-unknown-linux-gnu`: Rust `rlib` named `constant_time_eq`
from `src/lib.rs`, edition 2021. Set `--cfg 'feature="std"'` for BLAKE3's `std`
feature. Set `--cfg inline_asm_is_stable`: `build.rs` selects it unconditionally
for x86_64, including with the pinned Rust compiler. Do not select the
instruction-count test cfg. No dependency pins are needed: `rustversion` is
only used by `build.rs`.
