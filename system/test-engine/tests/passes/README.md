# Pass index acceptance

From the checkout containing the test engine and its tests:

```sh
sh system/test-engine/tests/passes/run.sh \
    /absolute/hlab-build /absolute/config /absolute/cas-test-tool /absolute/work
```

`TOOL` is the restored `content-addressed-store-testkit:tool`. The suite archives `HEAD`
and builds `test-engine:passes-probe`, so it can trace the driver even if the build action
for `test-engine:passes` reports a failing unit test. An optional fifth argument is an
already prepared workspace (for example a scratch archive with an interface overlay).
The suite needs Linux, `strace` with syscall injection, Perl, the Linux shell utilities,
and permission to trace its own children and to make a bind mount in a private unprivileged
mount namespace. It prints an evidence directory on failure and removes it on success.

The site map follows [Reuse](../../docs/reuse.md#directory). A real baseline of each path
checks the order in the tables and supplies the Linux syscall spellings and ordinals.
A mismatch is reported even though the suite can still interrupt the sites it identified.

| Fixture | Sites and outcome |
|---|---|
| An absent index, with an abandoned `.init.0` | O1 and N1–N6. Before the commit rename, `PASSES` is absent. After it, opening the index works. The abandoned directories remain unchanged across retry. |
| An index with both `entries` and `tmp` evicted | O1, O3–O5. Opening again recreates both directories. The `format` read is bounded to 26 bytes. |
| A cold publication and a replacement, with an abandoned `tmp/KEY.0` | W2–W9, with W8 applicable only to a new shard. A separate process sees only a miss or the complete old/new entry appropriate to the commit point. Failed post-commit calls still return an error. |
| A lookup of an existing entry | The index syscalls of L1/L2. After an interrupted lookup, a new process still sees the same complete entry. L3–L5 and L7 have no index syscalls. |

The matrix injects EIO and SIGKILL once per selected syscall occurrence. It verifies
from the trace that the injection reached the chosen site. W1 and L6 belong to the store
and are outside this matrix. The layout check verifies the modes and contents independently
of lookup, including the complete committed entry against its known-answer vector. It
compares the abandoned files and directories (identity and bytes) before and after retry.
An interrupted creation may leave a `format` that was already written before its rename.
For opening, creation and publication, the trace checks both `umask` calls without injecting
faults into them. The caller starts with `027`; restoring it must be the next syscall after
a failed call between the two.

Separate checks make two creators compete at N5, refuse a shard bind-mounted inside
the index, and trace L2 against a 64 MiB sparse entry. The latter requires `trailing bytes`
and no more than the documented read budget for those names: 285 entry bytes and one extra.
The tests cover process interruption on a live filesystem.
