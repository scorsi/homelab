# content-addressed-store-testkit

`cas-test-tool`, the executable that drives the [content-addressed store](../content-addressed-store/README.md)
for tests.

[`src/tool.rs`](src/tool.rs) is its source and [`build.sexp`](build.sexp) declares it as the public
target `content-addressed-store-testkit:tool`. It links the store's library. It is never installed.

## Commands

Commands do not discover an instance or change a pin. A reference (`REF`) is one argument:
`kind,decimal-size,b3:lowercase-hex`. Sizes count canonical bytes.

| Invocation after `cas-test-tool` | Result |
|---|---|
| `create ROOT 1 b3 none` | Create a new instance with all configuration values explicit. |
| `put-blob ROOT FILE` | Publish file bytes; print the typed reference. |
| `import ROOT DIR` | Publish a directory bottom-up; print the root tree reference. |
| `read ROOT REF` | Write verified canonical bytes to stdout. |
| `materialize ROOT REF DEST writable\|readonly` | Recreate a tree at a new destination. |
| `closure ROOT REF` | Print one reference per reachable typed object, root included, in unspecified order. |
| `verify ROOT check\|quarantine` | Check the instance, reporting inconsistencies and temporary leftovers. Only `quarantine` requests mutation. |
| `hash-blob` | Read stdin and print its plain blob id without an instance. |

## The native case of ownership

`content-addressed-store-testkit:ownership`, a `rust-binary` of `src/ownership.rs`, is the
one check of the store that is neither a scenario nor a unit test of its library: [that
`import` ignores the owner and the group of a
file](../content-addressed-store/docs/scenarios.md#the-one-native-case-ownership). It links
the store's library, starts the host's `unshare`, and fails on a host that cannot give a
process a second owner. **The engine builds it and no build runs it**: the gate starts the
restored program with the `PATH` of the host, which the `PATH` of a build action lacks.
