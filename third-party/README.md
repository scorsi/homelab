# Third-party source pins

See [HOMELAB-ADR-0009](../adr/HOMELAB-ADR-0009-third-party-source-dependencies.md).

`rust/<crate>/` holds one pin per crate: `archive.url` and `archive.sha256` use
the [bootstrap pin format v1](../bootstrap/README.md#commands-and-toolchain-scripts),
and `README.md` records provenance and the Rust library recipe. The archive
manifest names the private download `archive.crate` independently of the URL.
