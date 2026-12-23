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
4. Check that each label has one node: [packages](#packages).
5. Read and check [the trees](#trees): walk each package tree in the store, then check each
   node against its tree.
6. Check the trees against one another: [collisions](#collisions).
7. Materialize each package tree into [the staging directory](#the-staging-directory), every
   blob verified as it is written.
8. [Merge](#the-root) the trees into the root to be, remove the work directory, now without
   any file, compare the structure of the root to be with the trees that were read, and set its
   permissions.
9. [Publish](#publication) the root with one rename that replaces nothing.
10. Print the `package` lines and the `installed` line.

Steps 1 to 6 write nothing anywhere. Steps 7 and 8 write beside the destination only. **A
failure of steps 1 to 9 leaves no root**: the first failure ends the command with exit status 1,
after the staging directories are removed, with [two reserves](#failure): a removal that itself
fails is reported, and a command that is killed may leave them. Step 10 comes after the publication: a
failure to write the lines ends the command with exit status 1 too, and leaves the root, which
is complete ([publication](#publication)). An exit status of 0 says that the root is complete
and that the lines were written.

**Every node and every tree is read before anything is written.** Steps 3 and 5 read each node
and each tree that the candidate reaches, and the store verifies each as it is read: once step
6 has passed, only blobs can still be absent or altered. Nothing before step 7 opens a blob,
and step 7 verifies each as it writes it.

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

The destination is looked at before the store is opened, and again by the rename of step 9,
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
truncated, altered or not canonical, an unknown format version, the origin of a fetched package
and a command of a built package without the prefix `hlab-`. A node whose stored bytes are
altered is not read at all: the store reports it corrupt.

## Packages

The packages of the root are every package node read. With all of them read:

- **One node for one label.** Two package nodes with the same `name` and different references
  are refused.

Refusal, code `node`, without a reference before the text:

| Case | Text after `error node ` |
|---|---|
| two nodes for one label | `package LABEL is both REF and REF`, in bytewise order of the text forms |

## Trees

A package node names paths of its tree and lists no file
([the payload and the tree](formats.md#the-payload-and-the-tree)): the files of a package are
read from the store. For each package, in bytewise order of labels, its tree is
[walked](#the-walk), then its node is [checked against it](#the-node-against-its-tree). The
first fault ends the command; nothing was written.

### The walk

`Store.read_tree` gives the entries of one tree object, which the store verifies as it reads
it. The walk starts with the tree of the package, reference 0 of its node, whose entries are at
the root.

The entries of a tree are taken in their stored order, the bytewise order of their names. For
each entry in turn:

1. **It is counted**, at each path where the walk meets it, whether or not the walk met the same
   object elsewhere; the root of the package is no entry. The 1,048,577th entry of a package tree
   is refused: a package tree has [at most 1,048,576](formats.md#the-entries-of-a-package-tree).
   Each package has a count of its own.
2. **Its path** is its name at the root, and elsewhere the path of its directory, `/` and its
   name. It must be a [tree path](package-files.md#names): the name is valid UTF-8 and the path
   has at most 4,095 bytes. The store guarantees the rest of what an entry name is.
3. **A symbolic link** is refused.
4. **A file**, executable or not, is a file of the package: its path, its executable flag and
   the reference of its blob. The blob is not opened.
5. **A directory** has its tree read now, before the entries that follow it in its own
   directory. A tree without an entry is refused. Its entries are then walked, each in turn,
   before the walk goes on.

- A path has at most 4,095 bytes, so the walk goes at most 2,048 levels deep, whatever the
  open-file limit of the process: reading a tree keeps nothing open.
- The walk stops at the entry that passes the bound: that entry is not looked at, whatever it is,
  and no tree is read any more. A tree that describes more paths than a machine can list is thus
  refused after at most 1,048,576 entries, before the collisions are looked for and before
  anything is written. A fault of an earlier entry of the walk is reported instead, since it is
  met first.
- The tree of the package itself may have no entry: the package then has no file.
- A tree that two entries reference is a directory at each of their paths. How many times the
  store is asked for it is not specified.
- An absent or a corrupt tree is a [store failure](#store-failures), with the path of the entry
  that references it, `.` for the tree of the package.

Refusals, code `node`, written `error node REF: MESSAGE` with the reference of the package node:

| Case | `MESSAGE` |
|---|---|
| an entry beyond the 1,048,576th | `the tree holds more than 1048576 entries` |
| an entry whose path is not a tree path | `the tree holds "PATH", which is not a tree path` |
| a symbolic link | `the tree holds the symbolic link PATH` |
| a directory that holds nothing | `the tree holds the empty directory PATH` |

In the message `the tree holds "PATH", which is not a tree path`, `PATH` is written as [the store
writes a path](#store-failures), since its bytes may not be text; in the two after it, it is a tree
path, written as it is. For one entry the count is looked at first, then the path: a symbolic link
whose name is not valid UTF-8 is refused for its path.

### The node against its tree

Once the tree of a package is walked, the paths that its payload names are looked up among the
files that the walk found, in this order:

1. Each command, in the order of `commands`: its path is the path of a file, and that file is
   executable.
2. Each artifact, in the order of `artifacts`: its path is the path of a file. Then each of its
   `Beside NAME` requirements, in their order: the path that has the directory of the artifact
   and the leaf `NAME` is the path of a file, executable or not.

Refusals, code `node`, written `error node REF: MESSAGE` with the reference of the package node:

| Case | `MESSAGE` |
|---|---|
| a command that is not the path of a file | `command PATH is not a file of the package` |
| a command whose file is not executable | `command PATH is not executable` |
| an artifact that is not the path of a file | `artifact PATH is not a file of the package` |
| a beside requirement whose sibling is not a file | `PATH requires beside "NAME", and SIBLING is not a file of the package` |

- A path that is a directory of the tree, or that the tree does not hold, is not the path of a
  file.
- `PATH`, `SIBLING` and `NAME` are written as they are, `NAME` between double quotes. `SIBLING`
  is `NAME` when the artifact is at the root.
- `Capability` requirements are checked by nothing, as when the candidate was
  [prepared](candidates.md#checks): the node records them.
- This is where an output missing beside the artifact that needs it is refused, and a command
  that the tree does not hold as an executable file: before anything is written.

## Collisions

With every tree walked, the files of all the packages are compared. No path is provided by two
packages: neither a file of both, nor a file of one that is a directory of the other. Two
packages may share directories. The check reads the files that the walks found, whatever their
bytes are: a file that two packages provide is refused even when both reference the same blob,
and so are two packages that reference the same tree, unless it has no entry.

Refusal, code `node`, without a reference before the text:

| Case | Text after `error node ` |
|---|---|
| a collision | `packages A and B both provide PATH`, for the bytewise first such file path, `A` before `B` in bytewise order |

When more than two packages provide the path, the bytewise first two are named.

## The staging directory

Two directories are created in `PARENT`, with mode `0700`, under names that do not exist:

| Directory | Name | Holds |
|---|---|---|
| work | `.LEAF.hlab-package-work.XXXXXX` | One directory for each package, named by its decimal position, from `0`, in bytewise order of labels. |
| root to be | `.LEAF.hlab-package-root.XXXXXX` | The union of the package trees. It becomes the root. |

`XXXXXX` is six characters that the command chooses so that the name is new.

**A directory is read to its end or the command fails.** Every directory that the command reads,
to merge a tree, to compare the root to be, to set permissions or to remove a staging directory,
is read until the system says that nothing is left. An error of the system in between is a
failure, `error install PATH: ` and the system's message, `PATH` being the directory: it is never
taken for the end of the directory.

Each package tree is materialized into its directory of the work directory, in bytewise order
of labels, with `Store.materialize_tree … ~writable:true`. The store reads and verifies every
tree again before it creates its directory, and every blob as it writes its file. An absent or
a corrupt object is a [store failure](#store-failures), with the path that needs it: a blob,
since every tree was read in step 5, unless the store changed since.

No materialized tree is compared with its node. A node states nothing of a file but paths, and
those were checked in step 5 against the tree objects that the store now writes, each verified
again by its size and its digest: the same reference cannot give another tree. The structure of
what is written is compared once, as a whole, with what was read: [the root](#the-root) to be.

## The root

The trees are merged into the root to be, in bytewise order of labels: each entry of a package's
directory is moved to the same path of the root to be, a directory that exists there already
being merged entry by entry. The collisions were refused in step 6, so no file meets another;
one that does is the `install` error `PATH: already provided`, which a correct store never
produces.

The work directory is then removed. The root to be is walked once, without following a link, in
bytewise order of names, depth first: it holds exactly the files that the walks of step 5 found
for all the packages, each with the executable flag of its entry, in directories that hold
something. A difference, which only another process can make, is the `install` error
`the root to be differs from its packages: MESSAGE`:

| Case | `MESSAGE` |
|---|---|
| an entry that is neither a regular file nor a directory | `PATH is neither a file nor a directory` |
| a regular file that is a file of no package | `no package provides PATH` |
| a regular file whose owner execute bit differs from the executable flag of its entry | `the executable flag of PATH is not that of its package` |
| a directory that holds nothing | `the directory PATH is empty` |
| once the walk ends, a file of a package that it did not meet, the bytewise first | `PATH is absent` |

`PATH` is the path below the root to be, written as it is.

**This comparison is structural.** It looks at which paths exist, at the type of each entry, at
the execute bit of the owner of each file and at whether a directory is empty. It opens no file and
looks at no blob reference: it is a check on top of what the store verifies, not a second
verification of the bytes. That the contents are those of the candidate rests on the store:

- **A tree object is verified whole each time it is read**, its size and its digest, before any
  entry of it is used: first when step 5 walks it, again when step 7 materializes it. An object
  that became absent or corrupt in between is a [store failure](#store-failures), never a silent
  difference.
- **A blob is verified as it is written**, in step 7: its bytes go to a temporary file, which gets
  the name of its entry only once their size and their digest are those of the reference.

After that nothing reads the bytes again: a process that changes the contents of a file in a
staging directory, and neither its path, its type nor its execute bit, is not noticed.

The walk that compares also sets the permissions, whatever the umask, the deepest entries first
and the root to be last:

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
before, in step 8, so that a removal that fails is a failure without a root, as every other. Only
the lines of standard output follow. A failure to write them, on a full device or on a pipe whose
reader has closed it, is a [`system`](../../package-cli/docs/cli.md#standard-output) error, exit
status 1, that leaves the complete root in place.

Nothing is synchronized to disk: the durability of an installed root across a power loss is
decided with generations.

## Failure

Whatever fails, in steps 7 to 9, the command attempts to remove, before it exits, each staging
directory that it created and has not removed yet, its read-only directories being made writable
first. The removal of each is attempted whatever happens to the other. Two reserves hold wherever
this document says that the staging directories are removed: a removal that itself fails is
reported and leaves the directory, and a command that is killed may leave its directories.

A staging directory comes into use in three moments:

1. **It is created**, by one system call that fails if the name exists, and its path is recorded
   at once: from then on its removal is attempted.
2. **It is opened** by that path, which is not followed if it is a symbolic link. The command
   writes nothing in it before. If this fails, the failure is that of the system, and the command
   has a path but no descriptor: it removes what is at that path only if it is an empty directory.
3. **It is held open** until the removal is over. Everything that the command does itself in the
   directory goes through that descriptor; the store is given the path.

- **Only what the command created is removed.** Once a directory is open, the command empties the
  directory that it holds, whatever its path then names, and removes the path only while it still
  leads to that directory. No symbolic link is followed. Between the first two moments the command
  knows the directory by its path only: if another process put another directory there meanwhile,
  the command takes it for its own.
- **Whatever its depth, its names and the length of its paths**, what a staging directory holds
  can be removed: the removal uses no path longer than that of the staging directory, a number of
  open files that does not depend on the depth, and no name that the tree already has.
- **What is not removed is named.** A removal that fails is reported after the failure itself, as
  `error install cannot remove PATH: ` and a reason, `PATH` being the staging directory; the exit
  status stays 1. The reason is the system's message, a directory that is no longer at its path
  included (`No such file or directory`), `it is no longer the directory that was created`, or
  `out of memory`. Each directory is reported once: when the failure itself is the removal of the
  work directory in step 8, a second attempt is made, and the same line is not written twice.

- A command that is killed leaves the staging directories that exist at that moment. Their names
  start with `.LEAF.` and hold `hlab-package`; nothing reads them again, and a later installation neither removes nor
  reuses them.
- No failure of steps 1 to 9 leaves a root: before step 9 nothing is at `ROOT`, and step 9 is
  one rename.
- A filesystem failure of steps 7 and 8 that is not a store failure is
  `error install PATH: ` and the system's message. A tree with more levels than the open-file
  limit of the process leaves available fails so, or as a store failure, in step 7: the walk of
  step 5 has no such limit.
- Memory that OCaml cannot allocate is `error system out of memory`, at whatever step, and the
  removal of the staging directories is attempted as after any other failure. Some allocation
  failures end the process instead, inside [the
  store](../../../foundation/content-addressed-store/include/hlab-cas.h) or in the OCaml runtime:
  the command may then leave its staging directories, as one that is killed.

## Store failures

A failure of the store is `error store …`, or `error store-corrupt …` when the store reports
corruption. For an absent or a corrupt object, the line names the object and what needs it. It
ends as shown, `missing` being `corrupt` for a corrupt object; what precedes is the store's
message up to there, written for people.

| Object | Found in | The line ends with |
|---|---|---|
| the candidate node | step 3 | `missing REF as the candidate` |
| a package node that the candidate references | step 3 | `missing REF as package LABEL of the candidate` |
| a package node that a package requires | step 3 | `missing REF as package LABEL required by package LABEL` |
| the tree of a package | step 5 | `missing REF at "." of package LABEL` |
| a tree below it | step 5 | `missing REF at "PATH" of package LABEL` |
| a blob | step 7 | `missing REF at "PATH" of package LABEL` |

- `REF` is the text form of the object's reference, and `PATH` the path, relative to the root
  of the package tree, of the entry that references the object, written as
  [the store writes it](../../../foundation/content-addressed-store/include/hlab-cas.h): the
  bytes from `0x20` to `0x7e` as themselves, `"` and `\` after a backslash, any other byte as
  `\xHH`.
- A node is named with what references it from the nodes that were read (step 3).
- A tree is named with the path of the entry that the walk was following (step 5): the store's
  message for the read of a tree ends with `missing REF`, and the command adds the path and the
  package. Nothing is written to learn a path.
- A blob is found absent or corrupt in step 7 only: nothing before it opens a blob. The store's
  message for the materialization ends with `missing REF at "PATH"`, and the command adds the
  package. A tree that the store no longer gives in step 7, although step 5 read it, is
  reported the same way.
- A reference that gives an object a size that it does not have is a corrupt object for the
  read that meets it: the store verifies the size with the digest.
- Any other failure of the store (an instance that cannot be opened, a filesystem failure) is
  the store's message as it is.
