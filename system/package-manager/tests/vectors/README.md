# Package and candidate node vectors

These are the known-answer vectors specified in [Formats](../../docs/formats.md#known-answer-vectors).

- `accepted.tsv` records 15 accepted payloads, their ordered references and their canonical store
  node references. A package payload ends with its commands and the artifacts that state a
  requirement. Its file inventory and executable flags come from its referenced tree.
- `refused.tsv` records 53 refused payloads, the decoder each is given to and the exact
  diagnostic. `refused-file-list` exercises the unreleased layout that listed every file.
  The `*-case-order` pairs check bytewise path ordering for commands and artifacts.
- [`package-testkit:tool`](../../../package-testkit/README.md#vectors-the-known-answer-vectors-made-again)
  regenerates both files from its independent encoder in
  [`src/tool/vectors.ml`](../../../package-testkit/src/tool/vectors.ml). The
  [`package-systemtest:vectors` scenario](../../../package-systemtest/docs/cases.md#vectors)
  compares them byte for byte with these fixtures and checks their counts.

To regenerate them by hand, use the restored tool, the store's `cas-test-tool` and an existing
directory that contains neither file:

```sh
"$tool" vectors "$cas_test_tool" "$directory"
```
