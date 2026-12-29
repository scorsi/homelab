---
id: M0001
title: Toolchain bootstrap
status: closed
products: []
adrs: [HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008]
created: 2026-12-09
opened: 2026-12-09
closed: 2026-12-10
reference-revision: 5b790da
---

# M0001 — Toolchain bootstrap

## Goal

The routine bootstrap fetches the pinned Rust, OCaml and Zig toolchains, and the C runtime their
programs link against, from declared sources and verifies them, using only the listed prerequisites of
a Linux host. It makes the toolchains available inside an explicit work directory. A separate update
procedure changes a pin only after it has authenticated the upstream release. Later milestones add
their own build steps on top of this one.

## Scope

In:

- **`bootstrap/`** at the root of `main`, with a `README.md` that lists the prerequisites and the commands.
- **Pin files**, read but never interpreted beyond their contents: for each toolchain and platform, a
  `.url` file (one URL per line, tried in order) and a `.sha256` file in `sha256sum -c` format.
  - Rust: the official standalone archive of `rustc` and its standard library for `x86_64-linux`,
    and the Rust release signing key in its own file.
  - Zig: the official archive, used only for `zig cc` and `zig ar`, and Zig's minisign public key in
    its own file.
  - OCaml, which publishes no official binary: Debian's prebuilt `ocamlopt` and standard library.
  - C runtime: Debian's loader and shared libraries, so that prepared tools and linked programs run
    without the host's loader or libraries.
- **A fetch script** in POSIX `sh`:
  - it takes the work directory and the pins as explicit arguments, with no default;
  - it checks its prerequisites (POSIX `sh`, coreutils, `tar`, `xz`, `curl`);
  - it downloads into the work directory and verifies the SHA-256 before extracting;
  - an archive already present is verified again before it is reused;
  - it reports where each launcher and the C runtime policy are.
- **An update script** in POSIX `sh`, with every input explicit (pin, URLs, verification tool, keyring):
  - Zig: minisign signature against the pinned key, including the signed file name;
  - Rust: detached GPG signature against the pinned release key;
  - OCaml and C runtime: Debian's signed release metadata, then the package index, then each package;
  - it rewrites the `.url` and `.sha256` files only after verification, never commits, and never
    changes a public key.
- **Smoke checks**: a Rust program and its test, and an OCaml program, each built by the fetched
  toolchain and linked by `zig cc` against the pinned C runtime, then run.
- **Automated tests** for the scripts, using local fixtures (`file://` URLs, tampered archives, bad
  signatures).

Out:

- Building any project (M0002 adds the content-addressed store).
- Building a compiler from source; hosting mirrors; an in-house signature verifier.
- The offline recovery kit; macOS.

## Acceptance criteria

1. **Fetch without a work directory or a pin** fails. A missing prerequisite is reported by name.
2. **Fetch into a fresh work directory** downloads, verifies and extracts each pinned toolchain, builds
   and runs its smoke check, and exits 0.
3. **Refusal before extraction.** A tampered archive, a tampered cached archive or a mismatching
   `.sha256` is refused before anything is extracted or executed.
4. **URL fallback.** When the first URL fails, the next one is used. When every URL fails, the error is
   explicit.
5. **Host isolation.** No compiler on `PATH` is ever run. A failing fake `rustc`, `ocamlopt`, `zig` or
   `cc` placed first on `PATH` changes nothing. Linked programs use the pinned loader and libraries.
6. **Containment.** Everything is written inside the work directory, compiler caches included, and
   `git status` in the repository is unchanged.
7. **Update refusals.** Each update refuses to run without its explicit verification tool. A bad
   signature, a wrong key or a tampered index or package is refused, and the pin files stay unchanged.
8. **Pins are produced by the update script itself.** Re-running it for the committed releases
   reproduces the pin files byte for byte.
9. **Interruption.** Killing a fetch or an update at its publication steps leaves either the previous
   or the new state; a retry succeeds.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| No unverified archive is extracted or executed | HOMELAB-ADR-0006 | Fixture suite: tampered fresh and cached archives; per-toolchain replay |
| No tool from the host's `PATH` is used beyond the listed prerequisites | HOMELAB-ADR-0006 | Fake compilers first on `PATH`; restricted-`PATH` replay |
| A pin changes only after the upstream release has been authenticated | HOMELAB-ADR-0005 | Signature and index failure fixtures; release reproduction |
| Every choice is explicit: work directory, pins, verification tools, URLs | Repository rules | Missing-argument fixtures |
| The bootstrap writes only inside its work directory | HOMELAB-ADR-0006 | Containment checks; code reading of `bootstrap/tools/common.sh` |

## Bootstrap

On x86_64 Linux with the listed prerequisites, set `work` to a private directory outside the clone and
run `bootstrap/tools/fetch.sh "$work"` with the pins named in `bootstrap/README.md`. No compiler or
package manager is required on `PATH`.

## Demonstration

1. Clone the repository. Run the fetch script into a fresh work directory, with `PATH` restricted to the
   prerequisites. The smoke checks pass.
2. Flip one byte of a cached archive and fetch again: it is refused before extraction.
3. Run each update with its explicit verification tool: `git diff` shows no change to the pin files.

## Evidence

Platform: `shosai`, NixOS 26.05, Linux 6.18.66 x86_64. `W` is a private directory outside the
clone. Each command ran in a clean checkout of the revision named. Verification tools came from
`nix shell nixpkgs#minisign` (minisign 0.12) and `nix shell nixpkgs#gnupg` (`gpgv` 2.4.9), passed
by absolute path.

- `afccdf5` (Zig pinned): `bootstrap/tests/zig-check.sh "$W" "$MINISIGN"` exited 0 with eight PASS
  groups, from `explicit_inputs_and_prerequisites` to `signature_failure_preserves_pins`;
  `bootstrap/tests/pins-check.sh "$W"` passed both groups; `bootstrap/tests/zig-replay.sh "$W"` exited 0.
- `ea76aa8`: `bootstrap/tests/ocaml-replay.sh "$W"` printed `PASS ocaml_native_hello_on_restricted_path`.
- `8944b05`: `bootstrap/tests/rust-replay.sh "$W"` printed
  `PASS rust_native_program_and_test_on_restricted_path`: the pinned `rustc`, run by the pinned
  loader, compiled, linked with `zig cc` and ran a program and its test, with failing `zig`,
  `rustc`, `ocamlopt`, `cc` and `gcc` first on `PATH`.
- `5b790da`:
  - `bootstrap/tests/zig-replay.sh "$W"` and `bootstrap/tests/build-replay.sh "$W"` exited 0; the
    latter printed `PASS bootstrap_isolation_and_containment`.
  - `bootstrap/tests/rust-update-replay.sh "$W" "$GPGV"` printed `PASS rust_pin_reproduced`,
    `PASS tampered_archive_refused` and `PASS other_release_refused`.
  - The Zig update of *Demonstration* step 3 exited 0, and `git diff --exit-code -- bootstrap/pins`
    showed no change.

Not run: the authenticated reproduction of the `glibc-runtime-x86_64-linux` and
`ocaml-x86_64-linux` pins, which needs a Debian archive keyring approved by the owner. The
`libgcc-s1` entry was written from the Debian index referenced by the pin and its package was
checked against that index's SHA-256, but the index itself was not authenticated in this run.

## Divergences

None identified against the applicable decisions.

## Known limitations

- Since the twelfth landing of [M0007](./M0007-scenario-tests-in-the-common-language.md),
  `sh bootstrap/gate.sh WORK` alone judges a landing. The five real-archive
  shell replays cited in the evidence were replaced by on-demand scenarios
  (`29e5155f:system/test-cli/docs/gate.md:153-178`).

- No clean Linux machine or VM is available. The bootstrap is checked on the owner's workstation, with a
  `PATH` restricted to the prerequisites.
- Updates rely on verification tools (`minisign`, `gpg`, `gpgv`) and a Debian keyring provided by the
  host. That is acceptable because an update is an explicit action by the owner, not part of the
  bootstrap. The Debian keyring is not supplied by the repository.
- OCaml comes from Debian's packages, not from an upstream release.
- Linux x86_64 only.
- Pin replacement needs GNU coreutils with `mv --exchange --no-copy` and a compatible filesystem.
  `SIGKILL` can leave an inactive `.pin.*` directory in `bootstrap/pins/`.
- Restricted `PATH`, cache locations, unused external `HOME`/`TMPDIR` and Git status are observable
  containment checks, not a filesystem sandbox or a system-call trace.

## Review
