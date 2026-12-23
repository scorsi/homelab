# Installation

How [`hlab-package install`](../../package-cli/docs/cli.md#install) installs a candidate
(PACKAGE-ADR-0001). It reads one store and writes one directory, the root. It evaluates nothing,
builds nothing, starts no process and needs neither the workspace, the bootstrap nor the store that
built the packages: the store given holds the closure of the candidate, however it got there.

Installing activates nothing and creates no generation. The root holds the trees of the
packages and nothing else.

## Sequence

1. Read the command line. Look at [the destination](#the-destination).
2. Open the store. It is never created, repaired or written.
3. Read and check [the nodes](#nodes): the candidate, then every package node that it reaches.
4. Check the nodes against one another: [packages and collisions](#packages-and-collisions).
5. Compute [the closure](#the-closure) of the candidate: every tree and node is present and
   verified.
6. Materialize each package tree into [the staging directory](#the-staging-directory), every
   blob verified as it is written, and check each tree against its node.
7. [Merge](#the-root) the trees into the root to be, remove the work directory, now without
   any file, and set the permissions of the root to be.
8. [Publish](#publication) the root with one rename that replaces nothing.
9. Print the `package` lines and the `installed` line.

Steps 1 to 5 write nothing anywhere. Steps 6 and 7 write beside the destination only. **A
failure of steps 1 to 8 leaves no root**: the first failure ends the command with exit status 1,
after the staging directories are [removed](#failure). Step 9 comes after the publication: a
failure to write the lines ends the command with exit status 1 too, and leaves the root, which
is complete ([publication](#publication)). An exit status of 0 says that the root is complete
and that the lines were written.

## The destination

`ROOT` is the value of `--root`; `PARENT` is its parent directory and `LEAF` its last
component.

- `PARENT` is resolved once, with its symbolic links followed, and everything is then done
  under the resolved directory: the staging directories are created there, and the root is
  published there as `LEAF`. `LEAF` is used as written; `ROOT` ending with `/`, or whose last
  component is `.` or `..`, is refused.
- `PARENT` must be an existing directory. `ROOT` must not exist, whatever it is: a file, a
  directory, an empty one included, or a symbolic link, a dangling one included.
- `PARENT` must be neither the store nor a directory inside it: a store holds nothing but its
  objects, and `install` never writes to the one that it reads. The two resolved paths are
  compared. A store that holds the resolved path of `PARENT` under another name, through a mount
  of one of its directories, is not seen.
- The path and the names must leave room for the staging directories: `LEAF` is at most 229
  bytes long, and `PARENT/.LEAF.hlab-package-work.XXXXXX`, with `PARENT` resolved, at most 4,084.
  Below these bounds the length of the paths *inside* a package tree does not matter: they are
  reached from their directories, not by their whole path.
- The staging directories are siblings of the root, so they are on its filesystem, and the
  root to be is renamed without changing its parent: a directory that its owner may not write
  cannot be given another parent.

Refusals, code `install`:

| Case | Text |
|---|---|
| `ROOT` has no valid last component | `ROOT: not a path of a new directory` |
| `PARENT` cannot be resolved or looked at | `PARENT: ` and the system's message |
| `PARENT` is not a directory | `PARENT is not a directory` |
| `ROOT` exists | `ROOT exists` |
| `ROOT` cannot be looked at, for another reason than its absence | `ROOT: ` and the system's message |
| the names or the paths of the staging directories would be too long | `ROOT: File name too long` |
| `PARENT` is the store or lies inside it | `ROOT is inside the store STORE`, `STORE` as given |

They are made in the order of the table, before anything is written. A store whose path cannot
be resolved is not compared: opening it, in step 2, reports it.

The destination is looked at before the store is opened, and again by the rename of step 8,
which alone decides: a root that appears in between is not replaced.

## Nodes

The nodes are read with `Store.read_node`, which verifies them, the candidate first, then the
package nodes breadth first: those that the candidate references, in the order of its
references, then for each package read, in the order of reading, those that it references and
that were not read yet. A node is read once: two references are the same node when their bytes
are equal. A reference to a node that was read already is checked, at its place in that order, for the
name of check 4 alone, under the label of that reference.

For each node, in this order:

1. It is read. An absent or a corrupt node is a [store failure](#store-failures).
2. Its payload is [decoded](formats.md): as a candidate for the reference given, as a package
   for every other.
3. Its references are checked against its payload
   ([package](formats.md#references-of-a-package-node),
   [candidate](formats.md#references-of-a-candidate-node)).
4. For a package node: its `name` is the label under which it is referenced, the label at the
   same position in the `packages` of the candidate or in the `requires` of the package that
   references it; and its `platform` is the candidate's.

Refusals, code `node`, written `error node REF: MESSAGE` with the text form of the reference of
the node at fault:

| Check | `MESSAGE` |
|---|---|
| 2 | the decoder's message |
| 3 | the message of the check of references |
| 4, the name | `package NAME is referenced as LABEL` |
| 4, the platform | `package NAME is for platform OTHER, and the candidate for PLATFORM` |

What the decoders refuse is therefore refused before anything is written: a payload that is
truncated, altered or not canonical, an unknown format version, the origin of a fetched
package, a command of a built package without the prefix `hlab-`, and an output missing beside
the artifact that needs it, as the node states its files. A node whose stored bytes are altered
is not read at all: the store reports it corrupt.

## Packages and collisions

The packages of the root are every package node read. With all of them read, and before
anything is written:

- **One node for one label.** Two package nodes with the same `name` and different references
  are refused.
- **Collisions.** No path is provided by two packages: neither a file of both, nor a file of
  one that is a directory of the other. Two packages may share directories. The check reads the
  `files` of the payloads.

Refusals, code `node`, without a reference before the text:

| Case | Text after `error node ` |
|---|---|
| two nodes for one label | `package LABEL is both REF and REF`, in bytewise order of the text forms |
| a collision | `packages A and B both provide PATH`, for the bytewise first such file path, `A` before `B` in bytewise order |

## The closure

`Store.closure` of the candidate's reference reads and verifies every tree and every node that
the candidate reaches, and lists the blobs without opening them. An absent or a corrupt tree is
a [store failure](#store-failures). When it succeeds, only blobs can still be missing or
altered: the store does not open them here, and step 6 verifies each as it is written.

## The staging directory

Two directories are created in `PARENT`, with mode `0700`, under names that do not exist:

| Directory | Name | Holds |
|---|---|---|
| work | `.LEAF.hlab-package-work.XXXXXX` | One directory for each package, named by its decimal position, from `0`, in bytewise order of labels. |
| root to be | `.LEAF.hlab-package-root.XXXXXX` | The union of the package trees. It becomes the root. |

`XXXXXX` is six characters that the command chooses so that the name is new.

**A directory is read to its end or the command fails.** Every directory that the command reads,
to check a tree, to merge it, to set permissions or to remove a staging directory, is read until
the system says that nothing is left. An error of the system in between is a failure,
`error install PATH: ` and the system's message, `PATH` being the directory: it is never taken for
the end of the directory.

Each package tree is materialized into its directory of the work directory, in bytewise order
of labels, with `Store.materialize_tree … ~writable:true`. The store reads and verifies every
tree before it creates its directory, and every blob as it writes its file. An absent or a
corrupt object is a [store failure](#store-failures), with the path that needs it.

Each materialized tree is then checked against the `files` of its package node, since a decoder
sees no tree ([package node](formats.md#package-node)). The tree is walked without following a
link, in bytewise order of names, depth first. Refusals, code `node`, written
`error node REF: MESSAGE` with the reference of the package node:

| Case | `MESSAGE` |
|---|---|
| an entry that is neither a regular file nor a directory | `the tree holds PATH, which is neither a file nor a directory` |
| a regular file that `files` does not list | `the tree holds PATH, which the node does not list` |
| a regular file whose owner execute bit differs from its `executable` | `the tree and the node disagree on the executable flag of PATH` |
| a directory that holds nothing | `the tree holds the empty directory PATH` |
| once the walk ends, a file of `files` that it did not meet, the first in order | `the tree does not hold PATH` |

`PATH` is the tree path, as written in the payload when it is listed there.

## The root

The trees are merged into the root to be, in bytewise order of labels: each entry of a package's
directory is moved to the same path of the root to be, a directory that exists there already
being merged entry by entry. The collisions were refused in step 4 and each tree was checked
against its node, so no file meets another; one that does is the `install` error
`PATH: already provided`, which a correct store never produces.

The work directory is then removed. The root to be is walked once, as each package tree was in
step 6: it holds exactly the `files` of all the packages, each with its executable flag, in
directories that hold something. A difference, which only another process can make, is the
`install` error `the root to be differs from its packages: MESSAGE`, with the `MESSAGE` of the
[table of the walk](#the-staging-directory). The same walk sets the permissions, whatever the
umask, the deepest entries first and the root to be last:

| Entry | Permission bits |
|---|---|
| regular file | `0444` |
| executable file | `0555` |
| directory, the root included | `0555` |

- These are the bits that `Store.materialize_tree … ~writable:false` gives. An installed root
  is not written to: replacing it belongs to generations.
- The root holds no symbolic link, no special file and no empty directory. A candidate whose
  packages have no file installs an empty root.
- Times, owners and every other attribute are whatever the filesystem gives to new files: they
  are no part of a tree, and importing the root into a store yields the same tree whatever they
  are. For a candidate of one package, that import yields the reference of the package tree.

## Publication

The root to be is renamed to `PARENT/LEAF` with `renameat2` and `RENAME_NOREPLACE`: one system
call, which either publishes the complete root or fails and publishes nothing. There is no
other way to publish and no fallback: a filesystem that does not support the flag is a failure.

| Case | Text after `error install ` |
|---|---|
| `ROOT` exists | `ROOT exists` |
| any other failure of the rename | `ROOT: ` and the system's message |

Nothing of the installation is left to do once the root is published: the work directory is removed
before, in step 7, so that a removal that fails is a failure without a root, as every other. Only
the lines of standard output follow. A failure to write them, on a full device or on a pipe whose
reader has closed it, is a [`system`](../../package-cli/docs/cli.md#standard-output) error, exit
status 1, that leaves the complete root in place.

Nothing is synchronized to disk: the durability of an installed root across a power loss is
decided with generations.

## Failure

Whatever fails, in steps 6 to 8, each staging directory that the command created and has not
removed yet is removed before the command exits, its read-only directories being made writable
first. The removal of each is attempted whatever happens to the other, and also when the failure
came between the creation of a directory and its first use.

- **Only what the command created is removed.** The command keeps each staging directory open
  from its creation, and empties that directory, whatever its path then names. The path itself
  is removed only while it still leads to that directory. No symbolic link is followed.
- **Whatever its depth, its names and the length of its paths**, what a staging directory holds
  can be removed: the removal uses no path longer than that of the staging directory, a number of
  open files that does not depend on the depth, and no name that the tree already has.
- **What is not removed is named.** A removal that fails is reported after the failure itself, as
  `error install cannot remove PATH: ` and a reason, `PATH` being the staging directory; the exit
  status stays 1. The reason is the system's message, a directory that is no longer at its path
  included (`No such file or directory`), or `it is no longer the directory that was created`.
  Each directory is reported once: when the failure itself is the removal of the work directory
  in step 7, a second attempt is made, and the same line is not written twice.

- A command that is killed leaves its staging directories. Their names start with `.LEAF.` and
  hold `hlab-package`; nothing reads them again, and a later installation neither removes nor
  reuses them.
- No failure of steps 1 to 8 leaves a root: before step 8 nothing is at `ROOT`, and step 8 is
  one rename.
- A filesystem failure of steps 6 and 7 that is not a store failure is
  `error install PATH: ` and the system's message. A tree with more levels than the open-file
  limit of the process leaves available fails so, or as a store failure.

## Store failures

A failure of the store is `error store …`, or `error store-corrupt …` when the store reports
corruption. For an absent or a corrupt object, the line names the object and what needs it. It
ends as shown, `missing` being `corrupt` for a corrupt object; what precedes is the store's
message up to there, written for people.

| Object | The line ends with |
|---|---|
| the candidate node | `missing REF as the candidate` |
| a package node that the candidate references | `missing REF as package LABEL of the candidate` |
| a package node that a package requires | `missing REF as package LABEL required by package LABEL` |
| the tree of a package | `missing REF at "." of package LABEL` |
| a tree or a blob below it | `missing REF at "PATH" of package LABEL` |

- `REF` is the text form of the object's reference, and `PATH` the path, relative to the root
  of the package tree, of the entry that references the object, written as
  [the store writes it](../../../foundation/content-addressed-store/include/hlab-cas.h): the
  bytes from `0x20` to `0x7e` as themselves, `"` and `\` after a backslash, any other byte as
  `\xHH`.
- A node is named with what references it from the nodes that were read (step 3).
- The store's closure names an absent object and not what references it (step 5). When the
  object is the tree of a package, the line is the fourth of the table, for the first such
  package in bytewise order of labels. When it is a tree below one, **the path is not known
  without writing**: the command goes on to step 6, where the materialization of the package
  tree that needs it fails with the path, and reports that failure. The root does not exist
  either way.
- A blob is found absent or corrupt in step 6 only: nothing before it opens a blob.
- Any other failure of the store (an instance that cannot be opened, a filesystem failure, two
  sizes for one digest) is the store's message as it is.
