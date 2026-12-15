# cpufeatures 0.3.0

- Origin: <https://static.crates.io/crates/cpufeatures/cpufeatures-0.3.0.crate>
- Verification (2026-12-15): downloaded the archive and the [crates.io sparse index entry](https://index.crates.io/cp/uf/cpufeatures)
  over HTTPS. `sha256sum` on the archive matched the `cksum` for `cpufeatures`
  `0.3.0`, recorded in [`archive.sha256`](archive.sha256).
- Licence (`Cargo.toml`): `MIT OR Apache-2.0`.

Needed target on `x86_64-unknown-linux-gnu`: Rust `rlib` named `cpufeatures`
from `src/lib.rs`, edition 2024. No feature or probe `--cfg` values. No
dependency pins are needed: the `libc` edges in the manifest apply only to
other architectures, not x86_64.
