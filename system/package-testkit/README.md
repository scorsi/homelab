# package-testkit

The compiled tooling of the package product that exists for tests: one program, the tool,
which a scenario of [`package-systemtest`](../package-systemtest/README.md) places in an
environment. It reads and writes the store objects of the package manager **by a second
hand**: from [`formats.md`](../package-manager/docs/formats.md), with no source of the
package manager and no library of the workspace.

The project is the testkit of the product `package` (TEST-ADR-0001, "Projects of tests"), in
`system/` with the rest of the product. It is never installed and has no package.


## The target

| | |
|---|---|
| Label | `package-testkit:tool` |
| Rule | `ocaml-binary`, output `tool`, with `:distribution :relocatable` |
| Source | `src/tool.ml`, the command line; in `src/tool/`, one file for each verb, and two that they share: the layout of the objects, and the starting of the store's test tool |
| Links | nothing of the workspace; the `unix` library of the toolchain |
| Export | `^{:export :product}`: `package-systemtest` names it in a content |

```
tool node CAS-TEST-TOOL STORE REF
tool candidate CAS-TEST-TOOL STORE CASE REF [REF]
tool vectors CAS-TEST-TOOL DIRECTORY
```

- **`CAS-TEST-TOOL` is the store's test tool**, by its path, which the tool starts: to read
  an object of a store, which it verifies, and to hash bytes. The tool has no hash of its
  own and links no store.
- Every path is absolute, or relative to the working directory.
- **A `REF` that is no reference in its text form is a wrong command line**, for every verb.
- **When the test tool fails**, what it wrote on standard error is passed on, then `tool:
  PATH VERB exited with status N`, `PATH` being the test tool and `VERB` what it was asked;
  the status is 1.
- **The exit status** is 0 when the verb did what it says; 1 for what it refuses, with
  `tool: ` and the reason on standard error; 2 for a command line that is none of its verbs,
  with one line for each verb on standard error, in the order above.
- The package scenarios use this tool. The remaining shell suite still uses `decode-node.pl`
  and uses `make-invalid-candidate.pl` for the shared-directory injection fixture.

## `node`: what a node holds

It asks the test tool for the bytes of the object `REF` of `STORE`, **of whatever kind `REF`
is**, and reads them as the canonical bytes of a node. The store verifies a node before it
gives its bytes, so a node with a wrong envelope cannot be asked for as a node: **a test
publishes such a fixture as a blob**, `put-blob`, whose content is the bytes that it wants
read, and gives the reference of the blob. A node that the product wrote is asked for by
its own reference. It prints what
[its payload](../package-manager/docs/formats.md#package-node) says, one line for each
thing, the fields of a line separated by one tab.

For a candidate node:

```
candidate	PLATFORM	REVISION
named	LABEL	REF
```

For a package node:

```
package	NAME	built	PLATFORM
command	NAME
artifact	PATH
beside	NAME
capability	NAME	PATH
tree	REF
requires	LABEL	REF
```

- The lines are in the order of the payload: the first line; one `command` line for each
  command; for each artifact, its `artifact` line and then one line for each of its
  requirements, `beside` or `capability`; then the references, in the order of the node:
  `tree`, for a package, and one `requires` or `named` line for each label, the label of the
  payload with the reference at its rank.
- **It refuses**, with the status 1, a node that is not one: `not a canonical store node`
  (the envelope); `not a package manager payload`; `unknown HPKG kind`; `unknown HPKG
  version`; `not a built package`; `truncated node`; `invalid list count`; `trailing bytes`,
  in the envelope or in the payload; `unknown requirement tag`; `an artifact without
  requirement`; `invalid reference`, for a kind or an algorithm that the place does not
  take; `reference count mismatch`. The reason is followed by `: ` and `REF`.
- **A payload of fewer than six bytes is `not a package manager payload`**, as an envelope
  of fewer than six is `not a canonical store node`; and the kind is judged before the
  version: the order of [the format
  document](../package-manager/docs/formats.md#decoding-a-package-payload), which the Perl
  decoder did not have.
- A name is printed as it is: one that holds a tab or a line feed makes a line that reads
  two ways, and a test writes no such name.
- It judges nothing that the package manager judges beyond the layout: a command without its
  prefix is printed, not refused. What the product refuses is the product's to show.

## `candidate`: objects that the product did not write

It writes objects straight into `STORE`, at the paths of [the store's
layout](../../foundation/content-addressed-store/docs/store.md), each with the bytes of the
canonical envelope and the name that the test tool's hash gives them. **Neither the package
manager nor the store's library has a hand in it**: the store then verifies what was written,
when a test asks it (`cas-test-tool verify STORE check`).

It prints two lines: the reference of the candidate node, then that of its first package
node. The platform is `x86_64-unknown-linux-gnu` and the revision `r1`. `REF` is the tree of
each package, unless the case says otherwise.

| `CASE` | Writes a candidate of |
|---|---|
| `valid` | one package, `build-cli:hlab-build`, version 1, without command and without artifact |
| `version` | the same, with the format version 2 |
| `prefix` | the same as `valid`, with one command, `build` |
| `beside` | the same, with the command `bin/hlab-build` and an artifact `bin/hlab-build` that requires `runtime` beside it |
| `collision` | two packages, `build-cli:hlab-build` and `build-cli:other`, each as `valid`, on the same tree |
| `tree-entry-bound` | one package as `valid`, on a tree that the tool writes: 1,024 directories `d0001` to `d1024`, each the same tree of 1,023 files `f0001` to `f1023` whose content is the blob `REF`, and a link `z-link` to `target`. 1,048,577 entries, one above [the bound](../package-manager/docs/formats.md#bounds) |
| `shared-directory` | two packages, `kit:one` with the command `bin/hlab-one` on the tree `REF`, and `kit:two` without command on the second `REF` |

- A `CASE` that is none of these, a second `REF` where the case takes none or none where it
  takes one, and a `REF` of the wrong kind are wrong command lines.
- An object that exists already with its bytes is left; it is no failure. One that exists
  with other bytes is: `tool: PATH exists with other bytes`, with the status 1.
- **The objects are written for a store of a test**: with the mode that the store gives its
  own, `600`, in one write, with no temporary file and no sync. The store is one that the
  test made and that nothing else uses.

## `vectors`: the known-answer vectors, made again

It writes `accepted.tsv` and `refused.tsv` in `DIRECTORY`, which exists and holds neither:
the [known-answer vectors](../package-manager/docs/formats.md#known-answer-vectors) of the
package and candidate nodes, encoded from that document. The scenario
[`vectors`](../package-systemtest/docs/cases.md#vectors) compares them with the committed
files of `system/package-manager/tests/vectors/`.

- **The vectors are data, apart from the code that encodes them**: one table at the head of
  the module, with the name of each vector and the values that it is made of. The
  `README.md` beside the committed files names that module.
- The package manager's own tests go on reading the committed files.

## An engine that stands in

**Started by a path whose last name is `hlab-build`, the tool is an engine**: the package
manager is given that path as `--hlab-build`. A test copies the launcher `tool` under that
name, in a directory with the four other files of the distribution, and writes beside it
`hlab-build.plan`, as for [a stand-in of the
box](../test-testkit/docs/box.md#standing-for-another-program). The `package-declarations`
scenario uses this stand-in for the refusal of an artifact report without outputs.

It expects what the package manager gives an engine: `artifacts`, then options, each with
its value, then labels. `REPORT` is the value of `--emit`. The lines of the plan are done in
order:

| Line | Does |
|---|---|
| `record PATH` | Writes to `PATH`, a new file, how it was started: `argument TEXT` for each argument, in order; `environment NAME=VALUE` for each variable, in bytewise order; `input N`, the count of bytes that one read of standard input gave; `report-directory MODE`, the mode of the directory of `REPORT` in octal, or `report-directory absent`. |
| `say-output TEXT`, `say-error TEXT` | Writes `TEXT` and a line feed on standard output, or on standard error. |
| `replace-private ASIDE` | Puts a file `owned` in the directory of `REPORT`, renames that directory to `ASIDE`, creates it again with the mode `700`, and puts in it a file `sentinel` that holds `foreign`. |
| `report CASE` | Writes `REPORT`, an [artifact report](../build-engine/docs/formats.md#artifact-report) without artifact, from the format document: `empty-outputs`, for the consumer of `--consumer` and the labels given, sorted, each a target of the kind `ocaml` and the platform `x86_64-unknown-linux-gnu` with no artifact; `consumer`, the same for a consumer `other`; `different-labels`, the last label being `build-cli:unexpected`; `more-labels`, with that label more; `no-target`, with no target. |
| `signal SIGTERM` | Sends itself the signal. |
| `exit STATUS` | Exits. A plan ends with it. |

- Every path of a plan is absolute. A plan that is wrong, or a start that is not
  `artifacts` with paired options, is the stand-in's own failure: status 125 and
  `hlab-build: ` with the reason, as for the box.
- It judges nothing: what it was given is in the file of `record`, and the test asserts.
- **The whole plan is read first**, then how it was started, then what the lines of the
  plan need of the start: `--emit` is required only when a line uses `REPORT`, and
  `--consumer` only for `report`. The reasons of a refused plan are the box's texts, also
  where one names `exec`, which this plan has not. A line `# TEXT` is refused.
- **`record`** and **`report`** refuse a file that exists. A file that the stand-in makes
  has the mode `644`, whatever the mask. The arguments of `record` start with `artifacts`;
  its read of standard input is of 65,536 bytes at most; a line feed in an argument is
  written as it is.
- **The `environment` lines hold every variable that the tool has**, those that the shell
  of its launcher added included: which ones depends on the `/bin/sh` of the host. A test
  looks for the variable that it gave, and counts nothing.
- **`replace-private`**: `owned` is empty; `sentinel` holds `foreign` and no line feed; an
  `ASIDE` that exists is refused.
- **`report`**: a label given twice is written once. `different-labels` replaces the last
  label that was given, before the sort.

## Checks

The scenario [`tool`](../package-systemtest/docs/cases.md#tool) of `package-systemtest`, on
objects that a test wrote and on fixtures written by hand:

- `node`: a candidate node and a package node with commands, artifacts and both kinds of
  requirement, line for line; each refusal, on a fixture of its own;
- `candidate`: each case is written, the store verifies, and `node` reads it back to what
  the table says; `tree-entry-bound` has its count of entries, by the size of its two trees;
- `vectors`: the two files, with 15 and 53 lines;
- each wrong command line has the status 2 and writes nothing;
- the engine that stands in: each line of a plan, on a start that the test makes itself;
  each `report` case, read back by the bytes that the format document gives it; a plan that
  is wrong.
