# Action inspector fixtures

The `.action` files are handwritten bytes from [Action v2](../../../../build-engine/docs/formats.md#action).
No engine, inspector or vector encoder wrote them. The reference sizes and digests are literal
test values; the inspector does not look up the referenced objects. The scratch root `/scratch`
is encoded text, not a directory used by the test.

`valid.action` starts with hex `48424c440302` and puts the fields in format order, using
little-endian counts, lengths, sizes and step indices. It has one launcher step. Its first
argument joins an output, a mount and a literal with bytes `41 22 5c 0a ab`; the second has no
atoms. It has two environment entries, two inputs, two consumed files and four outputs with a mix
of file and stream sources. The expected report is in `inspector-checks.sexp`.

The other files are the following edits to `valid.action`; lengths and counts match the edited
fields except where the point is to truncate the file.

| File (without `.action`) | Bytes changed |
|---|---|
| `short-header` | Keep only the first five bytes. |
| `wrong-version` | Change the header version from `02` to `01`. |
| `truncated-toolchain` | Stop one byte before the end of `witness`, leaving the length `07 00 00 00`. |
| `trailing` | Append `00`. |
| `unknown-atom` | Change the first atom's tag, output `03`, to `ff`. |
| `empty-steps` | Set the step count to zero and remove the step. |
| `environment-order` | Swap the `A` and `Z` records. |
| `environment-duplicate` | Replace the `Z` record with a copy of the `A` record. |
| `inputs-order` | Swap the `in/a` and `in/b` records. |
| `consumed-order` | Swap the `dep/a` and `dep/b` records. |
| `bad-executable` | Set the `in/a` executable flag to `02`. |
| `relative-scratch-root` | Remove the leading slash from `/scratch`. |
| `parent-cwd` | Replace the cwd `.` with `..`. |
| `nul-path` | Replace the third byte of the stdout path with `00`. |
| `path-collision` | Set the stdout capture path to the input mount `in/a`. |
| `file-output-path-collision` | Set `archive`'s file source to `app`'s `out/app`, so two file outputs claim the same path. |
| `duplicate-output-path` | Change `log`'s source tag from stdout `02` to stderr `03`, keeping step index zero. Both `err` and `log` now name the same capture without creating a second file. |
| `output-step-range` | Point the `err` output at step 1 with only step 0 declared. |
| `non-executable-program` | Use mounted program tag `03` and the non-executable mount `in/a`. |
| `produced-is-mount` | Use produced program tag `02` and the mount `in/a`. |
| `no-earlier-step` | Use stdin file tag `02` and `in/c`, with no producer and no mount at that path. |
| `trailing-before-cross-check` | Append `00` to `no-earlier-step`. |
| `undeclared-mount` | Change the mount atom from `in/a` to unmounted `in/c`. |
