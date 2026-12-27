# Formats

Byte layouts of the build engine. They apply BUILD-ADR-0001 and
BUILD-ADR-0002. Concatenate fields in the order shown. Integers are unsigned, fixed-width and
little-endian. There is no padding, terminator, optional field or trailing data. A decoder
rejects unknown tags and versions, wrong order, duplicates, truncation and unused bytes.

- `bstr` is `length:u32 | bytes`. A `str` is a `bstr` restricted to UTF-8, with no Unicode normalization.
- `ref` is the 42-byte store reference: `kind:u8 | size:u64 | algorithm:u8 | digest:32 bytes`
  (see the store's [`docs/canonical.md`](../../../foundation/content-addressed-store/docs/canonical.md)). Its text form is `blob|tree|node,SIZE,b3:HEX`.
- `list<T>` is `count:u32 | T...`. "Sorted" means strictly increasing by the unsigned bytes of
  the named field, which therefore has no duplicates.
- Every structure starts with a header: the four ASCII bytes `HBLD`, `kind:u8`, `version:u8`.
  The current (kind, version) pairs are `(1, 4)` declaration set, `(2, 4)` declaration bundle,
  `(3, 2)` action, `(4, 1)` index entry, `(5, 3)` toolchain identity payload, `(6, 1)`
  graph summary and `(7, 1)` artifact report.
  Earlier declaration sets and bundles are not accepted.

## Declaration set

The canonical encoding of the declarations from one `build.sexp` file.

```
header(1, 4) | project:str | product:str | targets:list<target> | exports:list<export>
target   := rule:str | name:str | fields:list<field>  fields sorted by name
export   := target:str | visibility:u8               1 = product, 2 = public
field    := name:str | value
value    := scalar  OR  (4:u8 | items:list<scalar>)
scalar   := tag:u8 | text:str
```

| Scalar tag | Text represents |
|---|---|
| `1` | A string, including a literal source path or a dependency label. |
| `2` | An atom, written as a keyword in a build file, such as a `files` artifact kind. |
| `3` | A glob pattern; valid only as an item of a sources list. |

Targets are sorted by name; exports are sorted by their `target`. Each export names a target
in the same set, without the source form's `:` prefix. A target that has no export entry is
private to its project. Visibility, toolchain and platform are not fields of a target.
The registered rule schema determines the required fields, their types and allowed values, and
whether each list is a set or a sequence. The same schema validates build-file declarations and
decoded fields. Set items must be strictly sorted by tag, then text. Sequences preserve declared
order, and their schema specifies whether repetitions are allowed. Lists are not nested.
For Rust, flags and links are sequences without repetitions; features, cfgs, and source paths
and globs form sets. A link is encoded as its label: `:gen` for a target of the build file
referenced by value, and a label string as written (`:gen` and `p:gen` are distinct strings; the
core resolves both).

## Declaration bundle

The evaluated declarations of a whole workspace, used to run the build engine without evaluating build
files.

```
header(2, 4) | packages:list<package>                sorted by path
package  := path:str | set_length:u32 | v4 declaration set bytes
```

`path` is workspace-relative and must not have a `.git` component. The core applies the same
`<layer>/<project>` layout checks to paths from bundles as to discovered build files.

## Toolchain catalog

`toolchains.sexp` is a UTF-8 file at the workspace root, a data file of the common language: the
engine reads it with the [data profile](../../../foundation/sexp-lang/docs/language.md#profiles) of the
language's reader and evaluates nothing. Its first form is `(toolchain-catalog 2)`. `NAME`,
component references and location tags are symbols; host, target and paths are strings. How it
is read, under which limits, and its refusals are in the
[build file reference](build-files.md#toolchain-catalog).

```
(component NAME
  (members (file "PATH") ...)
  (pins (pin "WORKSPACE-PATH" "INSTALLED-SNAPSHOT-PATH") ...))

(toolchain NAME
  (host "HOST") (target "TARGET") (location bound) ; or relocatable
  (launcher "PATH") (uses COMPONENT ...)
  (libraries (library NAME "MODULE" ...) ...)
  (members (file "PATH") ...)
  (pins (pin "WORKSPACE-PATH" "INSTALLED-SNAPSHOT-PATH") ...))
```

Each field is required and unique, in any order; a list field may be explicitly empty.
Names are lower-case kebab-case as for projects. Component and toolchain names are unique in their
respective namespaces. `uses` names distinct components, which may be declared later in the file.
A component contributes its members and pins directly to the toolchain. Duplicate and overlapping
member declarations and duplicate pin paths on either side are errors, including after composition.
Host and target tokens contain only ASCII letters, digits, `_`, `-` and `.`. Linux host tokens
are the machine architecture followed by `-linux` (for example `x86_64-linux`). The selected
toolchain's `target` supplies the action platform; changing where that value is declared does
not change the action or toolchain identity encoding.

`libraries` declares the toolchain's module inventories. Library names are distinct, and module
names are distinct across the inventories of a toolchain. Each library has at least one module.
Module names start with an ASCII capital letter and contain only ASCII letters, digits, `_`
or `'`, up to 255 bytes. Toolchains without module inventories declare `(libraries)`.

Every declared path is relative, without empty, `.` or `..` components. Only a pin manifest on
the workspace side is relative to the workspace; all other paths are relative to the configured
toolchain root. The root is resolved to its canonical absolute path before use. Manifest paths
have the form `bootstrap/pins/PIN/MANIFEST.sha256`. Both copies must be regular files and byte-for-byte
equal. A manifest is a 64-digit lowercase hexadecimal SHA-256 digest, two ASCII spaces, an archive
basename and a final LF. The basename excludes whitespace in the bootstrap's pin format (ASCII
space, tab and CR), NUL, slash, backslash, `.` and `..`; it is at most 255 bytes. These manifests
attest the installed payloads; the installer verifies the archives and is responsible for
the integrity of the installed contents.

`file` selects one regular glue file: for example, a launcher, link driver or environment
script. Missing files, non-regular files (including symlinks), and symlinks in ancestors of
declared paths are refused. The launcher must be a declared executable file. There is no `tree`
form: the engine neither walks installed payloads nor includes them in its watch coverage.
The catalog is interim; the package manager will provide the toolchain's declared root and
installer hash.

## Toolchain identity

The identity is `b3:` followed by 64 lowercase hex digits. The digest is BLAKE3-256 of
`homelab-build-toolchain-identity` followed by one `0x00` byte, then the payload below.

```
header(5, 3) | name:str | host:str | target:str | launcher:str | location
             | pins:list<pin> | members:list<member> | libraries:list<library>
location := 1:u8 | canonical_absolute_root:bstr    (bound)
          | 2:u8                                  (relocatable)
pin      := workspace_manifest:str | installed_snapshot:str | basename:str | digest:32 bytes
member   := path:str | mode:u32 | ref             (ref kind is blob)
library  := name:str | modules:list<str>
```

Pins are sorted by workspace manifest path, members by full root-relative path, and libraries
and their modules by name, all bytewise.
The pin digest is the 32 bytes decoded from the SHA-256 manifest. The blob reference measures
the glue file's bytes. The mode contains file permission bits masked with octal `0777`; time,
ownership and inode numbering are not encoded. Component names and catalog formatting are not
encoded: only the expanded declarations are relevant. The version change leaves the action
record layout unchanged, but old toolchain identities and their action keys are not reused.

## Action

The canonical description of one closed command sequence. The engine validates and encodes the
same operation that it [executes](execution.md); backends cannot supply canonical bytes.
All input references are known before keying. Action v1 is not supported, and old keys
are neither read as v2 keys nor migrated.

```
header(3, 2) | toolchain:str | toolchain_identity:32 bytes | runner:ref | platform:str
             | policy | steps:list<step> | environment:list<variable>
             | inputs:list<file> | consumed:list<file> | outputs:list<output>
policy   := 1:u8 | scratch_root:bstr                 (local)
step     := program | argv:list<arg> | cwd:str | stdin | stdout:str | stderr:str
program  := 1:u8                                     (verified launcher)
          | 2:u8 | path:str                          (file made by an earlier step)
          | 3:u8 | path:str                          (executable input or consumed file)
arg      := list<atom>
atom     := 1:u8 | literal:bstr
          | 2:u8 | path:str                          (input or consumed mount)
          | 3:u8 | name:str                          (declared output)
stdin    := 1:u8                                     (/dev/null)
          | 2:u8 | path:str                          (file)
variable := name:bstr | value:bstr                    sorted by name
file     := path:str | executable:u8 | ref            sorted by mount path; ref kind is blob
output   := name:str | kind | role:str | abi | executable:u8 | source
kind     := 1:u8                                     (executable)
          | 2:u8                                     (static archive)
          | 3:u8                                     (log)
          | 4:u8 | owner:str | kind_name:str          (opaque backend-specific kind)
abi      := 0:u8                                     (absent)
          | 1:u8 | name:str
source   := 1:u8 | path:str                          (file)
          | 2:u8 | step_index:u32                    (stdout)
          | 3:u8 | step_index:u32                    (stderr)
```

- `toolchain_identity` is the raw [measured digest](#toolchain-identity), without a length or
  textual `b3:` prefix. `runner` is the blob reference of the toolchain launcher, including
  in an action that runs a mounted executable with that toolchain's runtime.
- The effective absolute scratch root is keyed: the current directory and generated paths can
  be observed or embedded by tools and tests. Resolving path aliases gives the same effective
  root; distinct roots are not treated as equivalent until relocation is proven.
- Steps, arguments and atoms preserve order. Atoms concatenate to form one argument; a path
  placeholder resolves lexically relative to the step's `cwd`. An empty argument list has no
  arguments after `argv[0]`; an empty atom list represents an empty argument.
- Paths other than `scratch_root` are relative to the action directory, with no empty, `.`
  or `..` component (`cwd` may be `.`). Environment names are nonempty and contain no `=`;
  neither names, values nor literal arguments contain NUL. Executable flags are `0` or `1`.
- The step list is nonempty. Step indices are zero-based. Outputs are sorted by leaf `name`.
  Duplicate names, duplicate or overlapping mount, capture and output file paths, and file/directory
  collisions are errors. A stream output names its capture location without creating a second file.
  A file output may also be used by a later step in the same action. A mounted program must
  name an executable mount; a produced program or unmounted standard input needs an earlier step.
- `output` holds every field of an artifact specification except its
  [runtime requirements](rules.md#runtime-requirements), which enter no action and no key. A
  consumed `file` holds its mount path, executable flag and reference, and nothing else of the
  specification of its artifact.

The format contains no rule name, label, action ID, trace name, producer key or build-file text.
Backend-specific values appear only in literal arguments and artifact specs. Consumed files use
blob references and executable flags, not any identity for the actions that produced them.

### Action key

`key = BLAKE3-256(prefix | action bytes)`, where `prefix` is the ASCII string
`homelab-build-action-key` followed by one `0x00` byte. The key is
written as 64 lowercase hex digits. It is not a store id: a blob with the same bytes as an action
has a different id. A store hashing error prevents the engine from producing a key.

## Index entry

The action index maps an action key to a validated result (BUILD-ADR-0002).

```
header(4, 1) | key:32 bytes | outputs:list<result> | checksum:32 bytes
result   := name:str | executable:u8 | ref            sorted by name
```

`checksum` is BLAKE3-256 of all preceding bytes of the entry. A failure to compute it is a
store error: publication leaves no new entry, and lookup does not report a miss.

### Index directory

```
INDEX/format                  the 28 bytes "build-engine-action-index 1\n"
INDEX/entries/HH/KEY          one entry; HH is the first two hex digits of KEY
INDEX/tmp/                    in-progress publications
```

- A missing `INDEX` directory is created with its `format` file. An existing one whose `format`
  differs is refused.
- **Publication**: write a new uniquely named provisional file in `tmp/` (step `written`) and
  fsync it (step `synced`). Prepare `entries/HH`, then validate the attempt immediately before
  renaming the file to `entries/HH/KEY` (step `renamed`). The rename is the commit point; failed
  validation leaves no new entry. After the rename, fsync `entries/HH` and, if it was created,
  `entries/`, then report `executed`. Replacing an existing entry for the same key is allowed.
- **Lookup**: no entry is a miss. An entry must be a regular file, not a symlink, with the
  exact length implied by the action's output names. An entry with a wrong length, that fails to
  decode, whose checksum differs or whose key differs from its file name is an `index-corrupt`
  error naming the file, never a miss. The output names and executable flags must match the
  action's specs, including internal outputs, or lookup reports the same error.
  Otherwise each output must be present in the store instance: a missing object is a miss
  (the action runs again and its new entry replaces this one); a corrupt object is a
  `store-corrupt` error. A hit binds the recorded files to their [artifact specifications](rules.md).
- Files in `tmp/` are never read as entries.

## Graph summary

The resolved graph of one workspace, as the engine built from that revision sees it
(BUILD-ADR-0001). [`hlab-build summarize`](../../build-cli/docs/cli.md#other-commands) writes it;
[`hlab-build affected`](../../build-cli/docs/cli.md#affected-on-summaries) compares two of them.

```
header(6, 1) | projects:list<project> | targets:list<target>
project  := name:str | product:str | targets:list<str>   sorted by name; target names sorted
target   := label:str | implementation:str | rule:str | fields:list<field>
          | dependencies:list<str> | inputs:list<input>   sorted by label
input    := path:str | executable:u8 | ref               sorted by path; ref kind is blob
```

- `projects` holds every project of the graph, one without target included, and the names of
  its targets. **It follows the header in every version of the summary, with this layout**: a
  reader lists the labels `PROJECT:TARGET` and their products from a summary of any version.
- `targets` holds exactly one entry for each label of `projects`.
- `implementation` is the identity of the implementation of the target's rule: the string that
  the backend registering the rule declares, `NAME SP VERSION`, where `NAME` is a name and
  `VERSION` a positive decimal number without leading zero. The backends declare `files 2`,
  `rust 1`, `ocaml 2` and `c 1`. A backend's version is raised by the change that alters what it derives
  from a declaration: the sources and dependencies it selects, its exports with their
  [runtime requirements](rules.md#runtime-requirements), its checks, its actions or its discovery.
- `rule` and `fields` are the target's normalized declaration, `fields` as in a
  [declaration set](#declaration-set): sorted by name, sets sorted, labels as written. The name
  of the target is in its label.
- `dependencies` are the resolved labels `PROJECT:TARGET` of the targets that the rule selects
  as dependencies, in declared order, each once, at its first occurrence. Each is a label of the
  summary.
- `inputs` are the resolved source files of the target: the path relative to the package
  directory, the executable flag (`0` or `1`) and the reference of the file's bytes.

A summary is written only for a graph that the engine accepts: the checks of names, layout,
exports, edges, inputs and cycles are those made before a build. Its reader checks the layout
above and not the schemas: the engine that compares two summaries need not know their rules.

- The reader checks names, labels, implementation identities and input paths, the orders stated
  above and the absence of duplicates, that `targets` and `dependencies` name labels of
  `projects`, and the encoding of the fields: names in order, known tags, UTF-8, and a glob only
  as an item of a list. The first invalid element ends the reading.
- **The texts of the fields are not interpreted.** The reader does not check that a glob is a
  valid pattern, that a string is a path or a label, that a list which its schema makes a set is
  sorted and has no duplicate, or that its items are of one kind. `affected` compares the fields
  as bytes; it resolves, opens and runs nothing that they name.
- A reader that meets another version than the one it writes reads the header and `projects`,
  and nothing after them.

The summary holds no toolchain identity, action, key, artifact specification or build-file text,
and nothing of the workspace's location: two checkouts of one revision have the same summary
bytes.

**Comparison.** When both summaries have the version that the engine writes, a target is
affected when its label is in one summary only, when the bytes of its `target` entry differ, or
when it has an affected target among its dependencies in either summary. When either version is
another one, every label of both `projects` lists is affected, and the reason is reported.

## Artifact report

What the requested targets of a workspace export, once they are built:
[`hlab-build artifacts`](../../build-cli/docs/cli.md#artifacts) writes it, for a program that
does not contain the engine. The engine never reads one.

```
header(7, 1) | consumer:str | targets:list<target>                sorted by label
target      := label:str | producer | artifacts:list<artifact>    artifacts sorted by name
producer    := 0:u8                                               (no toolchain)
             | 1:u8 | toolchain:str | platform:str
artifact    := name:str | kind | role:str | abi | executable:u8 | ref
             | requirements:list<requirement>
requirement := 1:u8 | name:str                                    (beside)
             | 2:u8 | name:str | path:str                         (capability)
```

- `consumer` is the name on whose behalf the labels were asked: that of the project, or the
  one that `--outside-consumer` gave.
- `targets` holds exactly one entry for each requested label `PROJECT:TARGET`, each once. The
  targets that they link are not listed.
- `producer` says what built the target's artifacts: the name of the toolchain that its rule
  backend fixes, and that toolchain's `target` in the [catalog](#toolchain-catalog), which is
  the platform of the target's actions. It is `0` for a rule without toolchain, whose exports
  are selected source files.
- `artifacts` holds every export of the target, in output-name order: neither an internal
  output nor an artifact that the target forwards from another. A target may export none.
- `name`, `kind`, `role`, `abi` and `executable` are those of the artifact's
  [specification](rules.md), with the layouts of `kind` and `abi` in the `output` of an
  [action](#action). `ref` is the blob reference of the artifact's bytes, which the store
  holds.
- `requirements` are the [runtime requirements](rules.md#runtime-requirements) of the
  specification, in their canonical order: beside requirements by name, then capabilities by
  name, then by path. A beside `name` is the output name of another artifact of the same
  target. An artifact without requirement has an empty list.

The report holds no action, key, toolchain identity, source path or build-file text, nothing of
the workspace's location and no time: one workspace, one configuration, one name of consumer
and one set of labels give the same bytes, whether the actions ran or were hits. **Which of
the three options gave the name is not in it.** It is a file, not an object of the
store: no closure follows its references.

## Known-answer vectors

[`tests/vectors/`](../tests/vectors/) holds a workspace, a fixture catalog and glue files,
and `expected.tsv`: fixture variant, target label, action ID, action bytes in hex, and key.
The workspace holds neither the language library nor the build vocabulary:
the scenario [`vectors`](../../build-systemtest/docs/cases.md#vectors) names those of the checkout that
holds the vectors in the configuration it writes, as `language-library` and `namespace-project` lines.
[`inspector vectors`](../../build-testkit/README.md#the-inspector), independent of the build engine,
packs the fields directly and sends the bytes to the store's `cas-test-tool hash-blob` for BLAKE3:

```sh
inspector vectors /absolute/path/to/cas-test-tool system/build-engine/tests/vectors
```

The `rust` toolchain is relocatable, on `x86_64-linux` for `x86_64-unknown-linux-gnu`.
Its pin names `bootstrap/pins/vector/payload.sha256`, `snapshot.sha256`, `payload.tar.xz`,
and digest bytes `00 01 … 1f`. The sorted members are `driver.sh` and `launcher.sh`,
both mode `0755`. Its fixture inventories are `base` (`First`, `Second`) and `optional`
(`Extra`). The identity is
`b3:22da67cb742ce73bb790ba6a080e4120681d71515e7f4d3d5f395a04d7806f9a`.

Replay the compile vectors with `hlab-build plan --scratch /homelab-action-vector-scratch`,
assuming the outputs of `vectors:lib`, `vectors:stat` and `vectors:native` (the blobs `abcd`,
`efgh` and `ijkl` respectively); see [the scenario](../../build-systemtest/docs/cases.md#vectors). The
binary's arguments link `stat` before `native` as declared, though `native` sorts first by label.
The `permuted` variant changes
the order of the static library's inputs and environment; the bytes are the same. The `producer`
variant changes the library's key but not its assumed output reference; the consumer's bytes
and key are the same. The scenario also checks that renaming the library target without changing
its artifact role leaves both its own and the consumer's bytes unchanged. The
[boundary suite](../tests/boundary.ml) resolves the internal
executable to the indexed fixture blob `vector test executable` and checks the `run` vector.

**What the vectors fix, row by row.** `expected.tsv` has nine rows, in this order: `base`
and `producer` for `vectors:lib`; `base`, `permuted` and `producer` for `vectors:stat`;
`base` for `vectors:native` and for `vectors:app`; and two of `base` for `vectors:check`.

- The fields of `vectors:lib compile` are in the table below. Those of the other rows are
  what [the Rust operations](execution.md#rust-operations) give for the declarations of
  the fixture's [build
  file](../tests/vectors/workspace/foundation/vectors/build.sexp.in), kept as `build.sexp.in`.
- **The `producer` variant** is the fixture with one line more at the end of
  `foundation/vectors/lib.rs`: `// changed producer` and a line feed.
- **An output that is an executable of Rust has the name of its crate as its role, and a
  log has `stdout` or `stderr`; neither has an ABI.**
- **An argument that joins a text and a path is two atoms**: `vec_lib=PATH` and
  `-Clink-arg=PATH` are a literal atom, up to and with the `=`, and a mount atom.

`vectors:lib compile`, key `7abb9e8c6ac83092c4710296f91cd25ba155a8ce3bf7cb3260252ab5c1ff8fbf`:

| Field | Bytes |
|---|---|
| `header` | `48424c440302` |
| `toolchain` | `0400000072757374` |
| `toolchain_identity` | `22da67cb742ce73bb790ba6a080e4120681d71515e7f4d3d5f395a04d7806f9a` |
| `runner` | `013700000000000000018075d20e654a3f9543a460900288be87592a0aebae296e1580689f062db17ece` |
| `platform` | `180000007838365f36342d756e6b6e6f776e2d6c696e75782d676e75` |
| `policy` | `011e0000002f686f6d656c61622d616374696f6e2d766563746f722d73637261746368` |
| `steps` | `01000000010900000001000000010e0000002d2d65646974696f6e3d323032340100000001140000002d2d63726174652d6e616d653d7665635f6c69620100000001110000002d2d63726174652d747970653d726c69620100000001210000002d2d7461726765743d7838365f36342d756e6b6e6f776e2d6c696e75782d676e7501000000010d0000002d436f70742d6c6576656c3d3201000000010d0000002d436465627567696e666f3d3001000000020b000000776f726b2f6c69622e72730100000001020000002d6f01000000030f0000006c69627665635f6c69622e726c696204000000776f726b01060000007374646f757406000000737464657272` |
| `environment` | `02000000060000004c435f414c4c01000000430400000050415448100000002f6e6f6e6578697374656e742f62696e` |
| `inputs` | `010000000b000000776f726b2f6c69622e72730001210000000000000001bd96667b3d816c356859e8c7a5684c1af1a0309302540a4e5d43eee8a243ac62` |
| `consumed` | `00000000` |
| `outputs` | `010000000f0000006c69627665635f6c69622e726c696204040000007275737404000000726c6962070000007665635f6c6962000001130000006f75742f6c69627665635f6c69622e726c6962` |
