# Independent Action v2 decoder

`decode.pl` reads canonical action files from `hlab-build plan --emit-actions` using the
[binary format specification](../../docs/formats.md#action).

```sh
perl decode.pl decode [--hash-tool /path/to/cas-test-tool] FILE...
perl decode.pl compare [--require-input-change] [--hash-tool /path/to/cas-test-tool] BASE_DIR BASE_REPORT HEAD_DIR HEAD_REPORT
perl decode.pl reencode FILE > rebuilt.action
sh check.sh /path/to/cas-test-tool /existing/work/directory
```

`decode` prints one block per file with named fields, list counts, zero-based step and argument
indices, and references as `blob,SIZE,b3:HEX`. Strings are double quoted, with nonprintable and
non-ASCII bytes written as `\xHH`. `--hash-tool` adds the computed key to each dump. `reencode`
writes the canonical bytes rebuilt from decoded fields.

`compare` takes the action directories and stdout reports of two `plan` runs. Every `action`
line must have a matching file and every `.action` file must be reported. An emitted discovery
action takes precedence over a `pending` continuation with the same label and ID. Output has
one line per label and ID, sorted bytewise:

```text
same LABEL ID KEY
changed LABEL ID BASE-KEY HEAD-KEY REASON...
only-base LABEL ID KEY-or-pending
only-head LABEL ID KEY-or-pending
pending LABEL ID
pending-base LABEL ID HEAD-KEY
pending-head LABEL ID BASE-KEY
```

Reasons are `input:PATH`, `consumed:PATH`, and `field:NAME`. Paths in reasons use `%HH` for
spaces, non-ASCII and nonprintable bytes, and percent signs. Equal keys must have equal bytes;
`--hash-tool` also checks each report key against its file. Standard error ends with
`summary same=N changed=N only-base=N only-head=N pending=N pending-base=N pending-head=N`.
`--require-input-change` repeats changed lines without an input or consumed change on stderr
and exits 1 if there are any.

The self-test checks the known-answer vectors, byte-for-byte round trips, rejected encodings
and plan comparisons. It uses core Perl and POSIX shell and leaves a fresh temporary directory
under the supplied absolute work directory, which must be outside the checkout.
