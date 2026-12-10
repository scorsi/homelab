---
id: M0001
title: Toolchain bootstrap
status: closed
products: []
adrs: [SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005, SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0007, SEKKEIZU-ADR-0008]
created: 2026-12-09
opened: 2026-12-09
closed: 2026-12-10
reference-revision: 179387b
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
| No unverified archive is extracted or executed | SEKKEIZU-ADR-0006 | `reject_before_extraction`, `verified_cache_reuse`, `release_smoke_isolation_and_containment` |
| No tool from the host's `PATH` is used beyond the listed prerequisites | SEKKEIZU-ADR-0006 | `fallback_and_isolation`, `release_smoke_isolation_and_containment` |
| A pin changes only after the upstream signature has been verified | SEKKEIZU-ADR-0005 | `signature_failure_preserves_pins`; signed release reproduction |
| Every choice is explicit: work directory, `minisign`, URLs | Repository rules | `explicit_inputs_and_prerequisites` |
| The bootstrap writes only inside its work directory | SEKKEIZU-ADR-0006 | `release_smoke_isolation_and_containment`; inspect `bootstrap/tools/common.sh` and `bootstrap/toolchains/zig/strategy.sh` for destinations |

## Bootstrap

On x86_64 Linux with POSIX `sh`, coreutils, `curl` with HTTPS, `tar` and `xz`, set `work` to a
private directory outside the clone and run `bootstrap/tools/fetch "$work" zig-x86_64-linux`. Expect `archive.tar.xz: OK`,
one passing test and `Zig: .../zig/zig`. No compiler or package manager is required on `PATH`.
Replay steps 1–2 below with `bootstrap/tests/replay "$work"` from a clean clone. For step 3,
use the exact `bootstrap/tools/update` invocation in `bootstrap/README.md` on `main`.

## Demonstration

1. Clone the repository. Run the fetch script into a fresh work directory, with `PATH` restricted to the
   prerequisites. The smoke check passes.
2. Flip one byte of the downloaded archive and run the fetch script again: it refuses before extraction.
3. Run the update script for Zig 0.17.1 with an explicit `minisign`: `git diff` shows no change to the pin
   files.

## Evidence

**Revision mapping.** The history of `main` was rewritten on 2026-12-10. Evidence below that cites an
earlier hash refers to the pre-rewrite history, which is no longer kept and whose intermediate
revisions were squashed.
`f1751d0`, the final pre-rewrite state, has the same tree as `179387b` except for `AGENTS.md`, which
gained the commit convention. `git diff --stat f1751d0 179387b` lists only that file. Later
rewrites the same day edited only commit messages; the trees are unchanged.
*Review* records a replay at `179387b`.

Review follow-up (`f1751d0`, NixOS 26.05, Linux 6.18.66 x86_64):

- `bootstrap/tests/check "$W" "$MINISIGN"` passed on the tree committed as `f1751d0`.
  `authenticated_release_identity` rejected valid signatures with the wrong version, wrong
  platform or missing filename. `interrupted_cache_and_retry` and `interrupted_pin_and_retry`
  killed the command before and after the cache rename, initial pin rename and pin exchange.
  Each retry succeeded; the visible cache was absent or complete and neither pin file pair was mixed.
- `bootstrap/tools/update "$W/official" zig-x86_64-linux "$MINISIGN" "$U.minisig" "$U" &&
  git diff --exit-code HEAD -- bootstrap/pins` verified the official release including the signed
  filename, exit 0 with no diff (`U` as below).

After the toolchain strategy split, on NixOS 26.05, Linux 6.18.66 x86_64, using the explicit
scratch directory `W`, release URL `U` and verifier `MINISIGN` as in the original run below:

- `7e434ff`: `bootstrap/tests/replay "$W/demo"` from a clean local clone passed, including the
  real Zig test, rejection of the corrupted cache and unchanged Git status.
- `7e434ff`: `bootstrap/tools/update "$W/update" zig-x86_64-linux "$MINISIGN" "$U.minisig" "$U" &&
  git diff --exit-code HEAD -- bootstrap/pins` verified the signature and exited 0 with no diff.
- `7e434ff`: the fixture key generator refused to overwrite the copied public key. `85d3783`
  changed only `bootstrap/tests/check` to copy strategy code without the release key. At that
  revision `bootstrap/tests/check "$W/fixtures" "$MINISIGN"` exited 0 (five PASS groups),
  including rejection of an unknown pin by both commands and an omitted pin by fetch.

Original implementation:

Implementation and interface: `c51becf:bootstrap/{fetch,update,common.sh,README.md}` on `main`.
The fixture suite (`c51becf:bootstrap/tests/check`) and release demonstration
(`c51becf:bootstrap/tests/replay`) have different oracles: only the latter runs the real compiler.

On NixOS 26.05, Linux 6.18.66 x86_64, at `c51becf`, `W` below denotes the explicit external
scratch directory. `MINISIGN` was the absolute path resolved inside `nix shell nixpkgs#minisign`.

- `bootstrap/tests/check "$W/fixtures" "$MINISIGN"` in a local clone: exit 0. Five PASS groups.
  Covered missing arguments and `xz`, fallback and exhausted URLs, cache reuse, fresh and cached
  tampering, an incorrect manifest, a modified signed archive and a wrong signer. Both signature
  failures preserved both existing pin files byte for byte.
- With `$W/checkout-alias` a symlink to the source root, `bootstrap/fetch "$W/checkout-alias/invalid-work"`
  failed with `work directory must be outside the checkout`; `test ! -e invalid-work` passed.
- `bootstrap/tests/replay "$W/demo"` in the clean local clone: exit 0.
  `archive.tar.xz: OK`, `All 1 tests passed.`, then `archive checksum mismatch` after overwriting
  the first cached byte. `release_smoke_isolation_and_containment` passed with unchanged Git status.
- `U=https://ziglang.org/download/0.17.1/zig-x86_64-linux-0.17.1.tar.xz`;
  `bootstrap/update "$W/reproduction" zig-x86_64-linux "$MINISIGN" "$U.minisig" "$U" &&
  git diff --exit-code HEAD -- bootstrap/pins`: the first download timed out (update exit 1).
  Repeating the same command verified the release signature and exited 0 with no diff against
  the two pin files originally generated by `update` in `3a37c68`.

## Divergences

None identified against the applicable decisions.

## Known limitations

- `SIGKILL` can leave a `.pin.*` directory in `bootstrap/pins/`. It is not active and need not
  be removed before retry. Manual cleanup and power-loss limits are documented in `bootstrap/README.md`.

- No clean Linux machine or VM is available. The bootstrap is checked on the owner's workstation, with a
  `PATH` restricted to the prerequisites.
- The update procedure relies on a `minisign` provided by the host. That is acceptable because an update
  is an explicit action by the owner, not part of the bootstrap.
- Linux x86_64 only.
- No build file: the language is undecided. The smoke check calls Zig directly.
- Pin replacement needs GNU coreutils with `mv --exchange --no-copy` and a compatible filesystem.
- Restricted `PATH`, cache locations, unused external HOME/TMPDIR and Git status are observable
  containment checks, not a filesystem sandbox or a system-call trace.

## Review

Separate review on 2026-12-10, by the design-session agent, which did not write the implementation.
It covered the evidence, the scripts and the replay.

Replay at `85d3783`, from a fresh clone, on `shosai` (NixOS 26.05, Linux 6.18.66 x86_64). The work
directories were outside the clone, and minisign 0.12 came from `nix shell nixpkgs#minisign`.

- `bootstrap/tests/check "$W/fixtures" "$MINISIGN"`: exit 0, five PASS groups.
- `bootstrap/tests/replay "$W/demo"`: exit 0. The real Zig 0.17.1 smoke test passed, the corrupted cache
  was refused with `archive checksum mismatch`, and
  `PASS release_smoke_isolation_and_containment`.
- `bootstrap/tools/update "$W/update" zig-x86_64-linux "$MINISIGN" "$url.minisig" "$url"`: exit 0 with
  `Signature and comment signature verified`. `git diff --exit-code -- bootstrap/pins` showed no diff,
  and `git status` was clean.

Code reading of `bootstrap/tools/common.sh` and `bootstrap/toolchains/zig/strategy.sh` at `85d3783`:

- Archives, cached ones included, are checked against the pin before extraction.
- Only the extracted compiler runs, with explicit caches, `HOME` and `TMPDIR` under the run directory.
- Optimisation modes are explicit, the work directory must lie outside the checkout, and no defaults
  were found.
- The evidence spans `c51becf`, `7e434ff` and `85d3783`. Between `7e434ff` and `85d3783`, only
  `bootstrap/tests/check` changes, so the replay above covers the proposed revision.

Findings, all minor, for the owner to decide:

1. `update` does not compare minisign's trusted comment (`file:…`) with the requested archive name. Any
   other release signed with the same key would be accepted under the URL being pinned. The risk is low,
   because the update is attended and prints the comment.
2. DoD item 4: corruption is tested, but interrupting a cache write or a pin publication is not. Both rely
   on atomic `mv` and were not exercised by a kill test. A killed `update` can leave a `.pin.*` directory
   under `bootstrap/pins/`.

The reviewer found no divergence from the applicable ADRs.

Replay at the rewritten reference `179387b` on 2026-12-10, from a fresh clone, on the same platform:

- `bootstrap/tests/check "$W/fixtures" "$MINISIGN"` exited 0 with eight PASS groups, including
  `authenticated_release_identity`, `interrupted_cache_and_retry` and `interrupted_pin_and_retry`.
  Both earlier findings are therefore resolved.
- `bootstrap/tests/replay "$W/demo"` exited 0 with `PASS release_smoke_isolation_and_containment`.
- `bootstrap/tools/update` for Zig 0.17.1 exited 0, `git diff --exit-code -- bootstrap/pins` showed no
  diff, and `git status` was clean.
