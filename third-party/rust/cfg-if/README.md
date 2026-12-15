# cfg-if 1.0.5

- Origin: <https://static.crates.io/crates/cfg-if/cfg-if-1.0.5.crate>
- Verification (2026-12-15): downloaded the archive and the [crates.io sparse index entry](https://index.crates.io/cf/g-/cfg-if)
  over HTTPS. `sha256sum` on the archive matched the `cksum` for `cfg-if` `1.0.5`,
  recorded in [`archive.sha256`](archive.sha256).
- Licence (`Cargo.toml`): `MIT OR Apache-2.0`.

Needed target on `x86_64-unknown-linux-gnu`: Rust `rlib` named `cfg_if` from
`src/lib.rs`, edition 2018. No feature or probe `--cfg` values. The optional
`rustc-dep-of-std` feature is disabled, so no dependency pins are needed.
