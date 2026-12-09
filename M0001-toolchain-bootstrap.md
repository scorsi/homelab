---
id: M0001
title: Toolchain bootstrap
status: opened
products: []
adrs: [SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005, SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0007, SEKKEIZU-ADR-0008]
created: 2026-12-09
opened: 2026-12-09
closed:
reference-revision:
---

# M0001 — Toolchain bootstrap

## Goal

The routine bootstrap fetches the pinned Zig toolchain from declared sources and verifies it, using only
the listed prerequisites of a Linux host. It makes the toolchain available inside an explicit work
directory. A separate update procedure changes a pin only after it has verified the upstream signature.
Later milestones add their own build steps on top of this one.

## Scope

In:

- **`bootstrap/`** at the root of `main`, with a `README.md` that lists the prerequisites and the commands.
- **Pin files**, read but never interpreted beyond their contents:
  - for each toolchain and platform, a `.url` file (one URL per line, tried in order) and a `.sha256` file
    in `sha256sum -c` format;
  - only Zig 0.17.1 for `x86_64-linux`;
  - Zig's minisign public key, in its own file.
- **A fetch script** in POSIX `sh`:
  - it takes the work directory as an explicit argument, with no default;
  - it checks its prerequisites (POSIX `sh`, coreutils, `tar`, `xz`, `curl`);
  - it downloads into the work directory and verifies the SHA-256 before extracting;
  - it reports where the toolchain is;
  - an archive already present is verified again before it is reused.
- **An update script** in POSIX `sh`:
  - it takes the pin name, the archive URLs, the signature URL and the path of a `minisign` binary, all
    explicitly;
  - it verifies the signature against the pinned public key, then rewrites the `.url` and `.sha256` files;
  - it never commits and never changes the public key.
- **A smoke check**: a trivial Zig program with one test, built and run by the fetched toolchain.
- **Automated tests** for the scripts, using local fixtures (`file://` URLs, tampered archives, bad
  signatures).

Out:

- Nim and every other toolchain.
- Building any project (M0002 adds Kura).
- Hosting mirrors.
- An in-house signature verifier.
- The offline recovery kit.
- macOS.

## Acceptance criteria

1. **Fetch without a work directory** fails. A missing prerequisite is reported by name.
2. **Fetch into a fresh work directory** downloads, verifies and extracts Zig, builds and runs the smoke
   check, and exits 0.
3. **Refusal before extraction.** A tampered archive, a tampered cached archive or a mismatching `.sha256`
   is refused before anything is extracted or executed.
4. **URL fallback.** When the first URL fails, the next one is used. When every URL fails, the error is
   explicit.
5. **Host isolation.** No `zig` on `PATH` is ever run. A failing fake `zig` placed first on `PATH` changes
   nothing.
6. **Containment.**
   - Everything is written inside the work directory, Zig's global and local caches included.
   - `git status` in the repository is unchanged.
7. **Update refusals.** The update script refuses to run without an explicit `minisign`. A bad signature
   (tampered archive, wrong key) is refused, and the pin files stay unchanged on any failure.
8. **The pins are produced by the update script itself.** Re-running it for Zig 0.17.1 reproduces the
   committed pin files byte for byte.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| No unverified archive is extracted or executed | SEKKEIZU-ADR-0006 | *test name* |
| No tool from the host's `PATH` is used beyond the listed prerequisites | SEKKEIZU-ADR-0006 | *test name* |
| A pin changes only after the upstream signature has been verified | SEKKEIZU-ADR-0005 | *test name* |
| Every choice is explicit: work directory, `minisign`, URLs | Repository rules | *test name* |
| The bootstrap writes only inside its work directory | SEKKEIZU-ADR-0006 | *test name* |

## Bootstrap

To be written by the implementation: the exact commands, the prerequisites and the expected output.

## Demonstration

1. Clone the repository. Run the fetch script into a fresh work directory, with `PATH` restricted to the
   prerequisites. The smoke check passes.
2. Flip one byte of the downloaded archive and run the fetch script again: it refuses before extraction.
3. Run the update script for Zig 0.17.1 with an explicit `minisign`: `git diff` shows no change to the pin
   files.

## Evidence

## Divergences

## Known limitations

- No clean Linux machine or VM is available. The bootstrap is checked on the owner's workstation, with a
  `PATH` restricted to the prerequisites.
- The update procedure relies on a `minisign` provided by the host. That is acceptable because an update
  is an explicit action by the owner, not part of the bootstrap.
- Linux x86_64 only.

## Review
