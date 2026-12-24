# Pass publication acceptance

From the checkout containing the test engine and its tests:

```sh
sh system/test-engine/tests/passes/run.sh \
    /absolute/hlab-build /absolute/config /absolute/cas-test-tool /absolute/work
```

`TOOL` is the restored `content-addressed-store-testkit:tool`. The suite archives `HEAD`,
builds `test-engine:passes` and drives its restored `test` executable. It needs Linux,
`strace` with syscall injection and permission to trace its own children, Perl, and the
base shell utilities. It removes its working directory on success and prints its path on
failure.

The cold publication follows [Reuse](../../docs/reuse.md#directory): four store puts
(including an empty stream), an exclusive staging file, its write and sync, creation of a
new shard, the commit rename, and the two directory syncs. The baseline trace checks that
sequence and identifies each syscall and its ordinal, including supporting calls in the
store and index. Every site is tried in a fresh fixture, first returning `EIO` and then
delivering `SIGKILL`. The trace must confirm the fault occurred at the chosen call. The time
limit is a guard against a hung process.

On this live filesystem only a successful commit rename makes a hit possible. A separate
lookup must return a miss before it, or a hit with exactly the expected files after it.
The filesystem check compares the committed entry with the `publication` known-answer vector
and independently inspects the index and the store's documented layout.
It allows an empty shard, complete already-published blobs, the single unfinished store
temporary, and after a death during staging the single abandoned pass temporary. A retry
must produce a complete hit without leaving new temporary files. This is process failure
testing; it does not simulate loss of buffered writes on power failure.
