# Bootstrap toolchains on x86_64 Linux

The bootstrap fetches pinned, verified toolchains into an explicit work directory
(HOMELAB-ADR-0006). `zig` is used only as `zig cc` and `zig ar`. Nothing is installed on the host.

## Prerequisites and work directory

Prerequisites: POSIX `sh`, Linux coreutils (`dirname`, `realpath`, `mkdir`, `mktemp`, `sha256sum`,
`mv`, `rm`, `cp`, `cat`, `chmod`, `env`, `uname`), `curl` with HTTPS and a CA bundle, `tar` with
`--strip-components`, and `xz`. The commands are run directly; no compiler, Nix or package manager
is needed on `PATH`.

Set `work` to a private directory outside the checkout. It holds downloaded archives and a fresh
`run.*` directory per invocation. The work directory may be new; its parent and existing contents
must be trusted. The archive cache is `WORK/cache/sha256/<digest>`. Each invocation checks a
private copy before extracting it into a fresh run directory. A changed pin gets a new cache key;
a bad entry for the current digest is refused until you inspect or remove it. Run directories are
not reused; remove unwanted runs to reclaim space. Do not move a run directory: launchers and
linked programs refer to its absolute paths.

## Fetch one toolchain

```sh
bootstrap/tools/fetch.sh "$work" zig-x86_64-linux
```

The command prints the absolute launcher path, `RUN/zig/run.sh`.

## Commands and toolchain scripts

`tools/fetch.sh WORK PIN ...` and `tools/update.sh WORK PIN ...`
select toolchains by exact pin name. An omitted or unknown pin is an error. Each toolchain keeps
its preparation code in `toolchains/<toolchain>/fetch.sh`, execution in
`toolchains/<toolchain>/run.sh` and pin authentication in `toolchains/<toolchain>/update.sh`.

`tools/common.sh` provides mirror fallback, checksum verification and atomic pin publication.
Fetch copies the pin files from a single directory generation before downloading anything for
that pin. If an update removes that generation before the copy completes, fetch fails; retry
after the update. Do not edit pin files in place during a fetch. Fetch never changes pins.

Pin format (v1), under `pins/PIN/`: the main artifact is named `archive`; secondary artifacts use
their package names. Each has a `.url` list and a `.sha256` manifest.

- `.url`: ordered HTTPS URLs, one per line (`file:///` also supported for local fixtures). No
  comments, blank lines, whitespace, redirects or shell expansion. Download errors advance to the
  next URL; verification errors stop immediately.
- `.sha256`: one lowercase SHA-256 digest, two spaces, the local file name, newline. The file name
  is independent of the mirror.

An update verifies the downloaded artifacts, then creates all the pin's files from that invocation.
Replacing an existing pin needs GNU `mv --exchange --no-copy` and a filesystem supporting atomic
directory exchange. Neither script commits changes. After an interrupted update, rerun the same
command. A `SIGKILL` can leave a `.pin.*` directory in `bootstrap/pins/`; once no update is
running, inspect and remove it manually. These operations use atomic renames; process
interruption tests do not establish durability across power loss.

## Change or reproduce a pin

Every verification tool is an explicit absolute path; the bootstrap never looks one up.

### Zig

Pass `/absolute/path/to/minisign SIGNATURE_URL ARCHIVE_URL...` after the pin name. The first
archive URL must end in the intended `zig-x86_64-linux-<version>.tar.xz` file name. After
minisign verifies both signatures against `toolchains/zig/zig.pub`, the update checks the
authenticated comment byte for byte: `timestamp:<decimal>`, `file:<exact filename>` and
`hashed`. The timestamp is not a freshness policy: the caller chooses the release.

```sh
url=https://ziglang.org/download/0.17.1/zig-x86_64-linux-0.17.1.tar.xz
bootstrap/tools/update.sh "$work" zig-x86_64-linux "$minisign" "$url.minisig" "$url"
git diff --exit-code -- bootstrap/pins
```

## Replays and checks

| Command | Checks |
|---|---|
| `tests/zig-check.sh WORK MINISIGN` | Local fixtures: missing arguments and prerequisites, URL fallback, cache reuse, tampered archives and signatures, interrupted cache and pin publication. A fixture compiler must not run. |
| `tests/pins-check.sh WORK` | A concurrent pin exchange cannot mix generations; a new pin selects a different cache entry. |
| `tests/zig-replay.sh WORK` | The real Zig archive on a restricted `PATH`; a corrupted cache is refused. |

Restricted `PATH` holds only the prerequisites and failing `zig`, `rustc`, `ocamlopt`, `cc` and
`gcc`; none may run. Cache locations, unused `HOME`/`TMPDIR` and Git status are observable
containment checks, not a filesystem sandbox or a system-call trace.
