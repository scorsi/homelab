# Package and candidate node vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors).

- `accepted.tsv` records each accepted payload, its ordered references and its canonical store
  node reference.
- `refused.tsv` records each refused payload, the decoder it is given to and the exact diagnostic.
- `encode.pl` writes both files. Its author used the format document and did not see the package
  manager implementation. It invokes the store's `cas-test-tool hash-blob` to compute BLAKE3
  digests.
- `check.sh` regenerates both files in a temporary directory and compares them byte for byte with
  the fixtures.

From the repository root, with the store's `cas-test-tool` already built:

```sh
perl system/package-manager/tests/vectors/encode.pl /absolute/path/to/cas-test-tool
sh system/package-manager/tests/vectors/check.sh /absolute/path/to/cas-test-tool
```
