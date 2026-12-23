# Package and candidate node vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors).

- `accepted.tsv` records 15 accepted payloads, their ordered references and their canonical store
  node references. A package payload ends with its commands and the artifacts that state a
  requirement. Its file inventory and executable flags come from its referenced tree.
- `refused.tsv` records 53 refused payloads, the decoder each is given to and the exact
  diagnostic. `refused-file-list` exercises the unreleased layout that listed every file.
  The `*-case-order` pairs check bytewise path ordering for commands and artifacts.
- `encode.pl` writes both files. Its author used the format document and did not see the package
  manager implementation. It invokes the store's `cas-test-tool hash-blob` to compute BLAKE3
  digests.
- `check.sh` regenerates both files in a temporary directory and compares them byte for byte with
  the fixtures, reporting any differences and failing if either file differs or has the wrong count.

From the repository root, with the store's `cas-test-tool` already built:

```sh
perl system/package-manager/tests/vectors/encode.pl /absolute/path/to/cas-test-tool
sh system/package-manager/tests/vectors/check.sh /absolute/path/to/cas-test-tool
```
