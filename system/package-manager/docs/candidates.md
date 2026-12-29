# Candidates

How [`hlab-package candidate`](../../package-cli/docs/cli.md#candidate) prepares a candidate
(PACKAGE-ADR-0001): a manifest of the named packages and of those they require, pinned to exact
objects of a store. A candidate creates no generation and activates nothing.

`hlab-package` contains no build engine. It evaluates [package files](package-files.md), runs
`hlab-build` as a process to resolve and build the targets that the packages reference, reads
the engine's [artifact report](../../build-engine/docs/formats.md#artifact-report), lays out
each package tree and writes the trees and the [nodes](formats.md) into the store. It resolves
no build label and reads no source file.

## Sequence

1. Read the command line and the [configuration](../../package-cli/docs/cli.md#configuration), and
   check [where `--work` lies](../../package-cli/docs/cli.md#the-paths-of-candidate).
2. Build the [index of projects](package-files.md#projects-and-the-index).
3. Resolve [the package graph](#the-package-graph) from the named labels: each package file
   that it reaches is [evaluated](package-files.md#evaluation) when it is first needed.
4. [Run the engine](#running-the-engine), once for each project that holds a package of the
   candidate, and read its report.
5. Make every [check](#checks): platforms, layouts, requirements, commands, collisions.
6. [Write](#writing) the trees, the package nodes and the candidate node into the store.
7. Print the `package` lines and the `candidate` line ([standard
   output](../../package-cli/docs/cli.md#candidate)).

The first refusal ends the command with exit status 1, or 2 for step 1. **`hlab-package` writes nothing into the
store before step 6**: a candidate that is refused leaves no tree and no node. What the engine
built and indexed in step 4 stays: those are build results, valid on their own, and no part of
a candidate.

## The source revision

`--revision` names the snapshot of the sources that the candidate is prepared from: the
identifier that the version control in use gives it, a Git commit today.

- It is 1 to 255 bytes, each from `0x21` to `0x7e`: visible ASCII without space. It is not
  interpreted.
- It is required, as every choice is: a candidate is prepared at an explicit revision.
- **Nothing verifies it.** `hlab-package` reads no version control, as the build chain never
  does (HOMELAB-ADR-0004): it does not check that the workspace is that revision, nor that the
  workspace is clean. Whoever asks for a candidate answers for the revision that it states.
- It is recorded in the [candidate node](formats.md#candidate-node) and nowhere else. A package
  node holds no revision: two candidates prepared at two revisions whose packages are built
  from the same bytes reference the same package nodes.
- <a id="the-word-workspace"></a>**`workspace` is the revision of a candidate that is prepared
  from a workspace as it is**, which may be no snapshot: the word that the [test
  command](../../test-engine/docs/planning.md#asking-the-package-manager) states for the
  candidate of a root (TEST-ADR-0002, "Contents"). It is of the form above and is accepted as
  any revision is: `candidate` and `install` do nothing else for it. **Such a candidate is
  never delivered**: it is installed into the directory of a run, and whoever composes a host
  refuses the word. No version control gives a snapshot that name: a candidate that is to be
  delivered states the identifier of its snapshot.

## The package graph

The packages of a candidate are the named packages and, transitively, those that they require.
A package is identified by its label `PROJECT:PACKAGE`.

- A label resolves through the index: `PROJECT` is a workspace project, its package file is
  evaluated, once for the command, and `PACKAGE` is one of the packages that it declares.
- The named labels are taken in bytewise order, each with what it requires, depth first, the
  requirements of a package in bytewise order of labels. A package is resolved once.
- A named package needs no export: exports concern requirements between packages, not a
  request on the command line, as for [the labels of a build](../../build-cli/docs/cli.md).
- A requirement of a package of the same project needs no export. A requirement of a package
  of another project needs an export visible to the requiring project, and may not point to a
  higher layer (HOMELAB-ADR-0003, HOMELAB-ADR-0004).
- Requirements form no cycle.
- A requirement is a requirement on a declared package. Nothing stands in for a package that is
  not declared yet: what software needs from outside its package and that no package provides
  is assumed present, and the package file says so in a comment.

Refusals, code `package`. `L` is the label of the requiring package and `R` the required label;
for a named label, the text has no `L: ` prefix and the layer, export and cycle cases do not
apply. For one label the checks are made in the order of the table.

| Case | Text |
|---|---|
| no project of the index has that name | `L: unknown project PROJECT in R` |
| the project has no package file, which an external project never has | `L: project PROJECT has no package file` |
| the package file declares no such package | `L: unknown package R` |
| the project of `R` is in a higher layer than that of `L` | `L: required package R is in a higher layer (WHERE)`, the directory of the project of `R` |
| `R` is of another project and is not exported | `L: required package R is not exported` |
| `R` is exported to its product, and `L` is of another one | `L: required package R has product visibility (PRODUCT, not PRODUCT)`, the product of `R` then that of `L` |
| `R` is on the path of requirements that leads to `L`, `L` included | `cycle in package requirements: A -> B -> A`, from `R` along that path back to `R` |

A package file that cannot be evaluated is its own
[diagnostic](package-files.md#diagnostics), reported when the file is first needed.

## Running the engine

The engine resolves the referenced labels **as dependencies of the package file's project**:
exports, visibility and layers are checked by the engine, once, with the rules of every other
dependency. The package manager checks none of them.

For each project that holds at least one package of the candidate with a placement, in bytewise
order of project names, `hlab-package` runs:

```
HLAB-BUILD artifacts --config BUILD-CONFIG --workspace WORKSPACE --store STORE --index INDEX
           --scratch SCRATCH --trace TRACE --consumer PROJECT --emit REPORT LABEL...
```

- The arguments are exactly these, in this order. `HLAB-BUILD`, `BUILD-CONFIG`, `WORKSPACE`,
  `STORE`, `INDEX`, `SCRATCH` and `TRACE` are the values of `--hlab-build`, `--build-config`,
  `--workspace`, `--store`, `--index`, `--scratch` and `--trace`, unchanged.
- `PROJECT` is the project. The `LABEL`s are the targets that the placements of its packages of
  the candidate name, each once, in bytewise order.
- `REPORT` is `PRIVATE/PROJECT.report`, in the private directory under `--work`. That directory is
  created before the first run, also when no project is run, and removed when the command ends. A
  failure to create it is a [`system`](../../package-cli/docs/cli.md#errors-and-exit-status)
  failure, `PATH: ` and the system's message. A failure to remove it is `error system cannot remove
  PATH: ` and a [reason](installation.md#failure): alone when everything else succeeded, in which
  case the candidate is in the store but no line of standard output says so, and after the other
  failure otherwise. A command that is killed, or that an allocation failure ends at once, may
  leave it, as [an installation](installation.md#failure) does.
- The program is started by its path, which is also its first argument, with an **empty
  environment**: nothing of the environment of `hlab-package` reaches the engine. Its standard
  input is `/dev/null`; it inherits standard output and standard error.
- The runs are sequential. A project whose packages place nothing is not run.
- [`hlab-build artifacts`](../../build-cli/docs/cli.md#artifacts) checks the labels for the
  consumer, builds what is missing through its normal path, publishes the outputs in the store
  and writes the report. A hit executes nothing.

Refusals, code `build`. The first ends the command; the engine's own diagnostic is already on
standard error.

| Case | Text |
|---|---|
| the program cannot be started | `cannot run HLAB-BUILD: ` and the system's message |
| it exits with a status other than 0 | `hlab-build artifacts for project PROJECT exited with status N` |
| it is ended by a signal | `hlab-build artifacts for project PROJECT was killed by signal N` |
| the report cannot be read | `artifact report for project PROJECT: ` and the system's message |
| the report does not decode | `artifact report for project PROJECT: MESSAGE`, the [decoder's](../src/artifact_report.mli) |
| the report has no target | `artifact report for project PROJECT: no target` |
| the report names another consumer | `artifact report for project PROJECT: consumer is OTHER` |
| the report does not hold exactly the labels asked | `artifact report for project PROJECT: targets differ from those asked` |

A label that the project may not consume (an unexported target of another project, a target of
a higher layer, an unknown target) is the engine's `graph` error, and reaches the caller as the
second case: the candidate is refused before any action of that run.

## Checks

Made in this order, once every report is read. Code `package`. The packages are taken in
bytewise order of labels; `L` is the label of the package.

### Each package

1. **Each placement**, in the order of the [normalized
   declaration](package-files.md#normalized-declarations); `T` is its target label:
   1. **Platform.** The report states what built `T`
      ([producer](../../build-engine/docs/formats.md#artifact-report)): the toolchain of its
      rule and the platform that this toolchain declares as its `target`. That platform is the
      candidate's; it is compared as the report gives it, and a token longer than a
      [platform](package-files.md#names) may be is another platform. An
      artifact that no toolchain of the platform produced is refused, a target whose rule has
      no toolchain included: its exports are source files, which no toolchain produced.
   2. **Outputs.** `:all` selects every artifact that the report lists for `T`. A list selects
      the artifacts of those output names, each of which the report lists.
   3. **Paths.** A selected artifact goes to the tree path `DIRECTORY/NAME`, or `NAME` when the
      directory is `.`, `NAME` being its output name. That text is a
      [tree path](package-files.md#names).
2. **Files.** The files of the package are the selected artifacts at their paths. No path is
   given twice, by one placement or by two, and no path of a file is a directory of another.
3. **Beside.** For each file, in bytewise order of paths, and each `Beside NAME` among the
   requirements of its artifact, in their order: the package places the export `NAME` of the
   same target at the path that has the file's directory and the leaf `NAME`. Another artifact
   at that path does not satisfy the requirement: it has neither the bytes nor the flag that
   the backend promised.
4. **Commands.** For each command name, in bytewise order: exactly one file of the package is
   executable and has that leaf. Its path is the command's path.
5. **Bounds.** In this order:
   1. **A directory.** No directory of the package tree, its root included, holds more than
      1,048,576 entries, files and directories together: the most that a tree of the store holds.
   2. **The tree.** The package tree has at most 1,048,576
      [entries](formats.md#the-entries-of-a-package-tree): the files of the layout and the
      directories that hold them, each path once, the root not counted. The count stops at the
      first entry beyond the bound.
   3. **The payload.** The payload of the [package node](formats.md#package-node) is at most
      65,536 bytes.

| Check | Text |
|---|---|
| 1.1, no toolchain | `L: target T has no platform: no toolchain produced its artifacts` |
| 1.1, another platform | `L: target T was produced by toolchain TOOLCHAIN for platform OTHER, not PLATFORM` |
| 1.2 | `L: target T has no output NAME` |
| 1.3 | `L: PATH is not a path of a package tree` |
| 2, twice | `L: PATH is placed twice`, the bytewise first such path |
| 2, file and directory | `L: PATH is both a file and a directory`, the bytewise first path of a file that is a directory of another; looked for once no path is given twice |
| 3 | `L: artifact PATH requires beside "NAME": the package places no output NAME of T at SIBLING` |
| 4, none | `L: command NAME is no executable file of the package tree` |
| 4, several | `L: command NAME is ambiguous: PATH and PATH`, the first two in bytewise order |
| 5.1 | `L: directory PATH holds N entries, more than 1048576`; `PATH` is `.` when the root is such a directory, and otherwise the bytewise first such directory |
| 5.2 | `L: the tree holds more than 1048576 entries` |
| 5.3 | `L: package node payload of N bytes exceeds 65536 bytes` |

The refusal of check 3 names the requirement (`beside "NAME"`), the package (`L`) and the
artifact (`PATH`, an output of `T`). Removing the requirement from the backend makes the same
declaration valid with no edit of the package file; a declaration never restates one.

A directory with too many entries makes a tree with too many: 5.1 comes first because it names the
directory, and 5.2 refuses the trees whose entries are spread over several. Both come before
anything is written. They look at a layout that is complete: it has one path for each artifact
that a placement selects, each stated by a report, so nothing in it is multiplied by sharing as in
a [tree of the store](formats.md#the-entries-of-a-package-tree).

`Capability` requirements are checked by nothing: no host states what it provides, and the
package that will provide a shell is not declared yet. They are [recorded](#writing) in the
package node. Until every package that software needs is declared, a candidate is not shown to
be complete.

The payload bounds what a package says beyond its files: its required packages, its commands
and the requirements of its artifacts. The files themselves are in the tree, which the payload
does not list ([bounds](formats.md#bounds)).

### The candidate

The root of a candidate is the union of the trees of its packages, the required ones included.

6. **Collisions.** No path is provided by two packages: neither a file of both, nor a file of
   one that is a directory of the other. Two packages may share directories. When more than two
   packages provide the path, the bytewise first two are named.
7. **Size.** The payload of the [candidate node](formats.md#candidate-node) is at most 65,536
   bytes.

| Check | Text |
|---|---|
| 6 | `packages A and B both provide PATH`, for the bytewise first such file path, `A` before `B` in bytewise order |
| 7 | `candidate node payload of N bytes exceeds 65536 bytes` |

A file that two packages provide is refused even when its bytes are the same in both.

## Writing

Nothing above wrote into the store. The packages are now written, each after those that it
requires, then the candidate.

- **Package tree.** One tree of the store for each directory of the layout, the deepest first,
  with `Store.put_tree`: a file is an entry of its leaf name, of type executable file or
  regular file as the report's `executable` says, that references the blob of the report; a
  directory is an entry that references its tree. The tree has nothing else: no symbolic link
  and no empty directory. The blobs are in the store already: the engine published them.
- **Package node.** `Store.put_node` with the references and the payload of the
  [package node](formats.md#package-node): the tree, then the node of each required package in
  the order of `requires`; the label, the origin `1`, the platform of the candidate, the
  required labels, the paths of the commands, and each file whose artifact states at least one
  requirement, with its path and those requirements, `Beside` and `Capability` alike and as the
  report gives them. A file whose artifact states none is in the tree alone.
- **Candidate node.** `Store.put_node` with the nodes of the named packages in bytewise order
  of labels, and the payload: the platform, the revision and those labels.
- Publishing an object that the store holds returns the same reference: preparing a candidate
  again writes nothing new.
- A store failure is `error store MESSAGE`, the store's message, or `error store-corrupt
  MESSAGE` for corruption. One that occurs between two writes may leave trees or package nodes
  that no candidate references: they are valid objects, and no candidate is printed.

### The plan, the tree and the node

A package that passed the checks is a plan: its files, each with its tree path, its executable
flag, the blob of its bytes and the requirements of its artifact, and the paths of its
commands. It is written as two objects that state different things, and no fact twice:

| Of the plan | Written in |
|---|---|
| which files exist, at which paths | the tree |
| which files are executable | the tree: the type of their entries |
| the bytes of each file | the tree: the references of their entries |
| the label, the origin, the platform, the required labels | the payload of the node |
| which files are commands | the payload: their paths |
| what the artifacts need where they run | the payload: the path of each artifact that states a requirement, with its requirements |

- The payload names paths of the tree and repeats nothing of them: that a command is executable
  is stated by its entry in the tree, and by check 4 before the tree is written.
- The tree that `candidate` writes is a package tree
  ([package node](formats.md#package-node)): it has the files of the plan and the directories
  that hold them, so no symbolic link and no empty directory, and its paths are tree paths
  (check 1.3).
- What `candidate` writes, `install` accepts: walking the written tree with `Store.read_tree`
  gives exactly the files of the plan, with their flags and their blobs, and every
  [check of a tree against its node](installation.md#trees) holds for it. Checks 3 and 4 are
  stronger than those of installation: they also require that the sibling be an output of the
  same target and that the command be unambiguous, which a node does not record.

## What a candidate depends on

The reference of a candidate is a function of:

- the named labels, the platform and the revision;
- the [normalized declarations](package-files.md#normalized-declarations) of its packages;
- for each target that they place, what the report states: the output names, executable flags,
  references and requirements of its artifacts.

It depends on nothing else: not on the text of a package file or of a `package.*` namespace
beyond the declarations they evaluate to, not on where the workspace, the store, the index or
the work directory lie, not on a time, and not on the host. The engine's part keeps its own
rules: an action key holds the scratch path
([action](../../build-engine/docs/formats.md#action)).

- **Preparing twice** with unchanged inputs executes no action, since every action is a hit,
  and prints the same references.
- **An edit that leaves the declarations equal**, in a package file or in a function of a
  `package.*` namespace, executes no action and changes no reference: neither the build graph
  nor the declarations changed.
- **An edit that changes the layout of one package** executes no action either, and changes the
  references of that package's tree and node, of the packages that require it and of the
  candidates that hold one of them. A candidate that holds none of them keeps its reference.
- **A package file is no input of the build**: `hlab-build` evaluates and builds a workspace
  identically with and without its package files.
