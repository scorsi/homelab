# arrayvec 0.7.9

- Origin: <https://static.crates.io/crates/arrayvec/arrayvec-0.7.9.crate>
- Verification (2026-12-15): downloaded the archive and the [crates.io sparse index entry](https://index.crates.io/ar/ra/arrayvec)
  over HTTPS. `sha256sum` on the archive matched the `cksum` for `arrayvec` `0.7.9`,
  recorded in [`archive.sha256`](archive.sha256).
- Licence (`Cargo.toml`): `MIT OR Apache-2.0`.

Needed target on `x86_64-unknown-linux-gnu`: Rust `rlib` named `arrayvec` from
`src/lib.rs`, edition 2018. No feature or probe `--cfg` values. BLAKE3 disables
arrayvec's defaults, including `std`. No dependency pins are needed.
